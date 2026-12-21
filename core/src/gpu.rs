//! Unified WGSL GPU compute processor (Vulkan/Metal/DX12) with reusable buffer pool and CPU fallback.

use anyhow::Result;

use crate::proto::LookParams;

/// Output frame produced by [`ShaderPipeline`].
#[derive(Debug)]
pub struct ProcessedFrame {
    pub width: u32,
    pub height: u32,
    /// Tightly packed RGBA8888 pixels.
    pub rgba: Vec<u8>,
}

/// GPU shader pipeline with automatic fallback when no Vulkan/Metal/DX12 adapter is available.
pub struct ShaderPipeline {
    #[cfg(feature = "gpu")]
    gpu: Option<GpuState>,
    backend_name: String,
    scratch: Vec<u8>,
}

impl std::fmt::Debug for ShaderPipeline {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ShaderPipeline")
            .field("backend", &self.backend_name)
            .finish()
    }
}

impl ShaderPipeline {
    /// Initialize the fastest available GPU compute backend, falling back cleanly to CPU.
    #[must_use]
    pub fn new() -> Self {
        #[cfg(feature = "gpu")]
        if let Ok(state) = GpuState::init() {
            let backend_name = state.backend_name.clone();
            return Self {
                gpu: Some(state),
                backend_name,
                scratch: Vec::new(),
            };
        }

        Self {
            #[cfg(feature = "gpu")]
            gpu: None,
            backend_name: "cpu".into(),
            scratch: Vec::new(),
        }
    }

    /// Human-readable active backend name (e.g. `"vulkan: AMD Radeon..."` or `"cpu"`).
    #[must_use]
    pub fn backend_name(&self) -> &str {
        &self.backend_name
    }

    /// Compute output dimensions accounting for quarter-turn rotation.
    #[must_use]
    pub fn output_dims(width: u32, height: u32, look: &LookParams) -> (u32, u32) {
        let rot = (look.rotation.round() as i32).rem_euclid(4);
        if rot == 1 || rot == 3 {
            (height, width)
        } else {
            (width, height)
        }
    }

    /// Apply `look` to tightly-packed RGBA8888 `src` into `dst` (reusing `dst`'s capacity).
    pub fn process_into(
        &mut self,
        src: &[u8],
        width: u32,
        height: u32,
        look: &LookParams,
        dst: &mut Vec<u8>,
    ) -> Result<(u32, u32)> {
        let (out_w, out_h) = Self::output_dims(width, height, look);
        let expected_in = (width as usize) * (height as usize) * 4;
        if src.len() < expected_in {
            anyhow::bail!("source frame buffer smaller than {width}x{height} RGBA");
        }

        if look.is_identity() {
            dst.clear();
            dst.extend_from_slice(&src[..expected_in]);
            return Ok((out_w, out_h));
        }

        #[cfg(feature = "gpu")]
        if let Some(gpu) = &mut self.gpu
            && gpu
                .run(&src[..expected_in], width, height, out_w, out_h, look, dst)
                .is_ok()
        {
            return Ok((out_w, out_h));
        }

        cpu_grade(
            &src[..expected_in],
            width,
            height,
            out_w,
            out_h,
            look,
            &mut self.scratch,
        );
        dst.clear();
        dst.extend_from_slice(&self.scratch);
        Ok((out_w, out_h))
    }
}

impl Default for ShaderPipeline {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(feature = "gpu")]
mod wgpu_impl {
    use super::*;
    use bytemuck::{Pod, Zeroable};

    #[repr(C)]
    #[derive(Clone, Copy, Pod, Zeroable)]
    struct Uniforms {
        dims: [u32; 4],
        grade_a: [f32; 4],
        grade_b: [f32; 4],
        scopes: [f32; 4],
    }

    struct Buffers {
        byte_len: u64,
        src: wgpu::Buffer,
        dst: wgpu::Buffer,
        readback: wgpu::Buffer,
        bind_group: wgpu::BindGroup,
    }

    pub(super) struct GpuState {
        pub(super) backend_name: String,
        device: wgpu::Device,
        queue: wgpu::Queue,
        pipeline: wgpu::ComputePipeline,
        layout: wgpu::BindGroupLayout,
        uniforms: wgpu::Buffer,
        buffers: Option<Buffers>,
    }

    impl GpuState {
        pub(super) fn init() -> Result<Self> {
            let instance = wgpu::Instance::default();
            let adapter =
                pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
                    power_preference: wgpu::PowerPreference::HighPerformance,
                    compatible_surface: None,
                    force_fallback_adapter: false,
                }))?;
            let info = adapter.get_info();
            let backend_name = format!("{:?}: {}", info.backend, info.name).to_lowercase();

            let (device, queue) =
                pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
                    label: Some("opencam-gpu"),
                    required_features: wgpu::Features::empty(),
                    required_limits: wgpu::Limits::downlevel_defaults(),
                    memory_hints: wgpu::MemoryHints::Performance,
                    ..Default::default()
                }))?;

            let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
                label: Some("opencam-grade"),
                source: wgpu::ShaderSource::Wgsl(include_str!("shaders/grade.wgsl").into()),
            });

            let layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
                label: Some("opencam-grade-layout"),
                entries: &[
                    wgpu::BindGroupLayoutEntry {
                        binding: 0,
                        visibility: wgpu::ShaderStages::COMPUTE,
                        ty: wgpu::BindingType::Buffer {
                            ty: wgpu::BufferBindingType::Storage { read_only: true },
                            has_dynamic_offset: false,
                            min_binding_size: None,
                        },
                        count: None,
                    },
                    wgpu::BindGroupLayoutEntry {
                        binding: 1,
                        visibility: wgpu::ShaderStages::COMPUTE,
                        ty: wgpu::BindingType::Buffer {
                            ty: wgpu::BufferBindingType::Storage { read_only: false },
                            has_dynamic_offset: false,
                            min_binding_size: None,
                        },
                        count: None,
                    },
                    wgpu::BindGroupLayoutEntry {
                        binding: 2,
                        visibility: wgpu::ShaderStages::COMPUTE,
                        ty: wgpu::BindingType::Buffer {
                            ty: wgpu::BufferBindingType::Uniform,
                            has_dynamic_offset: false,
                            min_binding_size: None,
                        },
                        count: None,
                    },
                ],
            });

            let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
                label: Some("opencam-grade-pl"),
                bind_group_layouts: &[Some(&layout)],
                immediate_size: 0,
            });

            let pipeline = device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
                label: Some("opencam-grade-pipe"),
                layout: Some(&pipeline_layout),
                module: &shader,
                entry_point: Some("main"),
                compilation_options: wgpu::PipelineCompilationOptions::default(),
                cache: None,
            });

            let uniforms = device.create_buffer(&wgpu::BufferDescriptor {
                label: Some("opencam-uniforms"),
                size: std::mem::size_of::<Uniforms>() as u64,
                usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
                mapped_at_creation: false,
            });

            Ok(Self {
                backend_name,
                device,
                queue,
                pipeline,
                layout,
                uniforms,
                buffers: None,
            })
        }

        fn ensure_buffers(&mut self, byte_len: u64) -> &Buffers {
            let needs_alloc = self.buffers.as_ref().is_none_or(|b| b.byte_len != byte_len);
            if needs_alloc {
                let src = self.device.create_buffer(&wgpu::BufferDescriptor {
                    label: Some("opencam-src"),
                    size: byte_len,
                    usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_DST,
                    mapped_at_creation: false,
                });
                let dst = self.device.create_buffer(&wgpu::BufferDescriptor {
                    label: Some("opencam-dst"),
                    size: byte_len,
                    usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_SRC,
                    mapped_at_creation: false,
                });
                let readback = self.device.create_buffer(&wgpu::BufferDescriptor {
                    label: Some("opencam-readback"),
                    size: byte_len,
                    usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
                    mapped_at_creation: false,
                });
                let bind_group = self.device.create_bind_group(&wgpu::BindGroupDescriptor {
                    label: Some("opencam-bg"),
                    layout: &self.layout,
                    entries: &[
                        wgpu::BindGroupEntry {
                            binding: 0,
                            resource: src.as_entire_binding(),
                        },
                        wgpu::BindGroupEntry {
                            binding: 1,
                            resource: dst.as_entire_binding(),
                        },
                        wgpu::BindGroupEntry {
                            binding: 2,
                            resource: self.uniforms.as_entire_binding(),
                        },
                    ],
                });
                self.buffers = Some(Buffers {
                    byte_len,
                    src,
                    dst,
                    readback,
                    bind_group,
                });
            }
            self.buffers.as_ref().expect("buffers initialized")
        }

        #[allow(clippy::too_many_arguments)]
        pub(super) fn run(
            &mut self,
            src_bytes: &[u8],
            in_w: u32,
            in_h: u32,
            out_w: u32,
            out_h: u32,
            look: &LookParams,
            dst_out: &mut Vec<u8>,
        ) -> Result<()> {
            let byte_len = src_bytes.len() as u64;
            let uniforms = Uniforms {
                dims: [in_w, in_h, out_w, out_h],
                grade_a: [look.exposure, look.contrast, look.saturation, look.warmth],
                grade_b: [look.tint, look.sharpen, look.vignette, look.distortion],
                scopes: [look.peaking, look.zebra, look.mirror, look.rotation],
            };
            self.queue
                .write_buffer(&self.uniforms, 0, bytemuck::bytes_of(&uniforms));
            self.ensure_buffers(byte_len);
            let b = self.buffers.as_ref().expect("buffers present");
            self.queue.write_buffer(&b.src, 0, src_bytes);

            let mut encoder = self
                .device
                .create_command_encoder(&wgpu::CommandEncoderDescriptor {
                    label: Some("opencam-enc"),
                });
            {
                let mut pass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor {
                    label: Some("opencam-grade-pass"),
                    timestamp_writes: None,
                });
                pass.set_pipeline(&self.pipeline);
                pass.set_bind_group(0, &b.bind_group, &[]);
                pass.dispatch_workgroups(out_w.div_ceil(8), out_h.div_ceil(8), 1);
            }
            encoder.copy_buffer_to_buffer(&b.dst, 0, &b.readback, 0, byte_len);
            self.queue.submit(std::iter::once(encoder.finish()));

            let slice = b.readback.slice(..);
            let (tx, rx) = std::sync::mpsc::channel();
            slice.map_async(wgpu::MapMode::Read, move |res| {
                let _ = tx.send(res);
            });
            let _ = self.device.poll(wgpu::PollType::wait_indefinitely());
            rx.recv()??;

            let view = slice.get_mapped_range();
            dst_out.clear();
            dst_out.extend_from_slice(&view);
            drop(view);
            b.readback.unmap();
            Ok(())
        }
    }
}

#[cfg(feature = "gpu")]
use wgpu_impl::GpuState;

fn cpu_grade(
    src: &[u8],
    in_w: u32,
    in_h: u32,
    out_w: u32,
    out_h: u32,
    look: &LookParams,
    dst: &mut Vec<u8>,
) {
    dst.resize((out_w * out_h * 4) as usize, 255);
    let gain = 2.0_f32.powf(look.exposure);
    let warmth = look.warmth * 0.14;
    let tint = look.tint * 0.10;
    let mirror = look.mirror > 0.5;
    let rot = (look.rotation.round() as i32).rem_euclid(4);

    for oy in 0..out_h {
        let vy = (oy as f32 + 0.5) / out_h as f32;
        for ox in 0..out_w {
            let mut ux = (ox as f32 + 0.5) / out_w as f32;
            let mut uy = vy;
            if mirror {
                ux = 1.0 - ux;
            }
            (ux, uy) = match rot {
                1 => (uy, 1.0 - ux),
                2 => (1.0 - ux, 1.0 - uy),
                3 => (1.0 - uy, ux),
                _ => (ux, uy),
            };
            let ix = ((ux * in_w as f32) as u32).min(in_w - 1);
            let iy = ((uy * in_h as f32) as u32).min(in_h - 1);
            let si = ((iy * in_w + ix) * 4) as usize;
            let di = ((oy * out_w + ox) * 4) as usize;

            let mut r = (src[si] as f32 / 255.0) * gain * (1.0 + warmth);
            let mut g = (src[si + 1] as f32 / 255.0) * gain * (1.0 - tint);
            let mut b = (src[si + 2] as f32 / 255.0) * gain * (1.0 - warmth + tint * 0.5);

            r = (r - 0.5) * look.contrast + 0.5;
            g = (g - 0.5) * look.contrast + 0.5;
            b = (b - 0.5) * look.contrast + 0.5;

            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            r = y + (r - y) * look.saturation;
            g = y + (g - y) * look.saturation;
            b = y + (b - y) * look.saturation;

            if look.vignette > 0.001 {
                let dx = ux - 0.5;
                let dy = uy - 0.5;
                let falloff = (1.0 - look.vignette * (dx * dx + dy * dy) * 1.7).clamp(0.15, 1.0);
                r *= falloff;
                g *= falloff;
                b *= falloff;
            }

            dst[di] = (r.clamp(0.0, 1.0) * 255.0) as u8;
            dst[di + 1] = (g.clamp(0.0, 1.0) * 255.0) as u8;
            dst[di + 2] = (b.clamp(0.0, 1.0) * 255.0) as u8;
            dst[di + 3] = 255;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shader_pipeline_applies_exposure_and_rotation() {
        let mut pipe = ShaderPipeline::new();
        let src = [100u8, 100, 100, 255].repeat(16 * 8);
        let look = LookParams {
            exposure: 1.0,
            rotation: 1.0,
            ..Default::default()
        };
        let mut out = Vec::new();
        let (w, h) = pipe
            .process_into(&src, 16, 8, &look, &mut out)
            .expect("process");
        assert_eq!((w, h), (8, 16));
        assert_eq!(out.len(), 8 * 16 * 4);
        assert!(
            out[0] > 180,
            "exposure +1 stop should brighten pixel: {}",
            out[0]
        );
    }
}
