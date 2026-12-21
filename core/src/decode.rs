//! Low-latency video decoder supporting H.264, HEVC, raw I420, and raw RGBA streams.

use anyhow::{Result, bail, ensure};

use crate::proto::Codec;

/// Reusable video decoder emitting tightly-packed RGBA8888 frames.
pub struct VideoDecoder {
    codec: Codec,
    #[cfg(feature = "decode")]
    ff: Option<FfmpegDecoder>,
}

impl std::fmt::Debug for VideoDecoder {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("VideoDecoder")
            .field("codec", &self.codec)
            .finish()
    }
}

impl VideoDecoder {
    /// Create a decoder configured for `codec`.
    pub fn new(codec: Codec) -> Result<Self> {
        #[cfg(feature = "decode")]
        let ff = match codec {
            Codec::H264 | Codec::Hevc | Codec::Av1 => Some(FfmpegDecoder::open(codec)?),
            Codec::Rgba | Codec::I420 => None,
        };
        Ok(Self {
            codec,
            #[cfg(feature = "decode")]
            ff,
        })
    }

    /// Active codec.
    #[must_use]
    pub fn codec(&self) -> Codec {
        self.codec
    }

    /// Decode `payload` into tightly-packed RGBA8888 inside `out`, returning `(width, height)`.
    /// Returns `Ok(None)` when the codec needs more packets before emitting a frame.
    pub fn decode_into(
        &mut self,
        payload: &[u8],
        hint_width: u32,
        hint_height: u32,
        out: &mut Vec<u8>,
    ) -> Result<Option<(u32, u32)>> {
        match self.codec {
            Codec::Rgba => {
                let expected = (hint_width as usize) * (hint_height as usize) * 4;
                ensure!(
                    payload.len() == expected,
                    "raw RGBA frame size mismatch: got {}, expected {expected}",
                    payload.len()
                );
                out.clear();
                out.extend_from_slice(payload);
                Ok(Some((hint_width, hint_height)))
            }
            Codec::I420 => {
                i420_to_rgba(payload, hint_width, hint_height, out)?;
                Ok(Some((hint_width, hint_height)))
            }
            Codec::H264 | Codec::Hevc | Codec::Av1 => {
                #[cfg(feature = "decode")]
                {
                    let dec = self.ff.as_mut().expect("ffmpeg decoder opened");
                    dec.decode(payload, out)
                }
                #[cfg(not(feature = "decode"))]
                {
                    let _ = (payload, hint_width, hint_height, out);
                    bail!("compressed decode disabled in this build")
                }
            }
        }
    }
}

/// Fast BT.709 I420 (YUV420p) to RGBA8888 conversion without external dependencies.
pub fn i420_to_rgba(src: &[u8], width: u32, height: u32, dst: &mut Vec<u8>) -> Result<()> {
    ensure!(
        width > 0 && height > 0 && width.is_multiple_of(2) && height.is_multiple_of(2),
        "I420 requires even non-zero dimensions"
    );
    let w = width as usize;
    let h = height as usize;
    let y_len = w * h;
    let uv_len = (w / 2) * (h / 2);
    ensure!(
        src.len() >= y_len + uv_len * 2,
        "truncated I420 frame: got {}, need {}",
        src.len(),
        y_len + uv_len * 2
    );
    let y_plane = &src[..y_len];
    let u_plane = &src[y_len..y_len + uv_len];
    let v_plane = &src[y_len + uv_len..y_len + uv_len * 2];

    dst.resize(y_len * 4, 255);
    for row in 0..h {
        let uv_row = (row / 2) * (w / 2);
        for col in 0..w {
            let y = y_plane[row * w + col] as f32;
            let u = u_plane[uv_row + col / 2] as f32 - 128.0;
            let v = v_plane[uv_row + col / 2] as f32 - 128.0;
            let r = (y + 1.5748 * v).clamp(0.0, 255.0) as u8;
            let g = (y - 0.1873 * u - 0.4681 * v).clamp(0.0, 255.0) as u8;
            let b = (y + 1.8556 * u).clamp(0.0, 255.0) as u8;
            let di = (row * w + col) * 4;
            dst[di] = r;
            dst[di + 1] = g;
            dst[di + 2] = b;
            dst[di + 3] = 255;
        }
    }
    Ok(())
}

/// Fast BT.709 RGBA8888 to I420 (YUV420p) conversion for direct V4L2 virtual camera output.
pub fn rgba_to_i420(rgba: &[u8], width: u32, height: u32, dst: &mut Vec<u8>) {
    let w = width as usize;
    let h = height as usize;
    let y_len = w * h;
    let uv_w = w / 2;
    let uv_h = h / 2;
    let uv_len = uv_w * uv_h;
    dst.resize(y_len + uv_len * 2, 128);

    let (y_plane, uv_rest) = dst.split_at_mut(y_len);
    let (u_plane, v_plane) = uv_rest.split_at_mut(uv_len);

    for row in 0..h {
        let row_off = row * w;
        for col in 0..w {
            let i = (row_off + col) * 4;
            let r = rgba[i] as i32;
            let g = rgba[i + 1] as i32;
            let b = rgba[i + 2] as i32;
            let y = ((54 * r + 183 * g + 19 * b) >> 8).clamp(0, 255) as u8;
            y_plane[row_off + col] = y;
        }
    }

    for uy in 0..uv_h {
        let y0 = uy * 2;
        for ux in 0..uv_w {
            let x0 = ux * 2;
            let idx = (y0 * w + x0) * 4;
            let r = rgba[idx] as i32;
            let g = rgba[idx + 1] as i32;
            let b = rgba[idx + 2] as i32;
            let u = (((-29 * r - 99 * g + 128 * b) >> 8) + 128).clamp(0, 255) as u8;
            let v = (((128 * r - 116 * g - 12 * b) >> 8) + 128).clamp(0, 255) as u8;
            let ui = uy * uv_w + ux;
            u_plane[ui] = u;
            v_plane[ui] = v;
        }
    }
}

#[cfg(feature = "decode")]
mod ff_impl {
    use super::*;
    use anyhow::Context;
    use ffmpeg_next as ffmpeg;

    pub(super) struct FfmpegDecoder {
        decoder: ffmpeg::decoder::Video,
        decoded: ffmpeg::frame::Video,
        rgba: ffmpeg::frame::Video,
        scaler: Option<ffmpeg::software::scaling::Context>,
        last_dim: (u32, u32, ffmpeg::format::Pixel),
    }

    impl FfmpegDecoder {
        pub(super) fn open(codec: Codec) -> Result<Self> {
            ffmpeg::init()?;
            let id = match codec {
                Codec::H264 => ffmpeg::codec::Id::H264,
                Codec::Hevc => ffmpeg::codec::Id::HEVC,
                Codec::Av1 => ffmpeg::codec::Id::AV1,
                _ => bail!("non-compressed codec passed to FFmpeg"),
            };
            let found = ffmpeg::decoder::find(id).context("FFmpeg decoder missing")?;
            let mut ctx = ffmpeg::codec::Context::new_with_codec(found);
            ctx.set_flags(ffmpeg::codec::Flags::LOW_DELAY);
            // Use slice-level threading for low latency without frame-delay buffering.
            ctx.set_threading(ffmpeg::threading::Config {
                kind: ffmpeg::threading::Type::Slice,
                count: std::thread::available_parallelism()
                    .map(|n| n.get().min(4))
                    .unwrap_or(2),
            });
            let decoder = ctx.decoder().open_as(found)?.video()?;
            Ok(Self {
                decoder,
                decoded: ffmpeg::frame::Video::empty(),
                rgba: ffmpeg::frame::Video::empty(),
                scaler: None,
                last_dim: (0, 0, ffmpeg::format::Pixel::None),
            })
        }

        pub(super) fn decode(
            &mut self,
            packet: &[u8],
            out: &mut Vec<u8>,
        ) -> Result<Option<(u32, u32)>> {
            let pkt = ffmpeg::Packet::copy(packet);
            self.decoder.send_packet(&pkt)?;
            let mut produced = None;
            while self.decoder.receive_frame(&mut self.decoded).is_ok() {
                let w = self.decoded.width();
                let h = self.decoded.height();
                let fmt = self.decoded.format();
                if self.last_dim != (w, h, fmt) {
                    self.scaler = Some(ffmpeg::software::scaling::Context::get(
                        fmt,
                        w,
                        h,
                        ffmpeg::format::Pixel::RGBA,
                        w,
                        h,
                        ffmpeg::software::scaling::Flags::BILINEAR,
                    )?);
                    self.last_dim = (w, h, fmt);
                }
                if let Some(scaler) = &mut self.scaler {
                    scaler.run(&self.decoded, &mut self.rgba)?;
                    let stride = self.rgba.stride(0);
                    let row_bytes = (w as usize) * 4;
                    let data = self.rgba.data(0);
                    out.clear();
                    out.reserve(row_bytes * h as usize);
                    for row in 0..h as usize {
                        let start = row * stride;
                        out.extend_from_slice(&data[start..start + row_bytes]);
                    }
                    produced = Some((w, h));
                }
            }
            Ok(produced)
        }
    }
}

#[cfg(feature = "decode")]
use ff_impl::FfmpegDecoder;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rgba_i420_round_trip_preserves_luma() {
        let mut rgba = Vec::with_capacity(8 * 8 * 4);
        for _ in 0..64 {
            rgba.extend_from_slice(&[200, 200, 200, 255]);
        }
        let mut i420 = Vec::new();
        rgba_to_i420(&rgba, 8, 8, &mut i420);
        assert_eq!(i420.len(), 64 + 16 + 16);

        let mut back = Vec::new();
        i420_to_rgba(&i420, 8, 8, &mut back).expect("decode i420");
        assert_eq!(back.len(), rgba.len());
        assert!((back[0] as i32 - 200).abs() <= 3, "got {}", back[0]);
    }
}
