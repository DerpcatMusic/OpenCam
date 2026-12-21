//! Direct virtual-camera output — writes YUV420 directly via V4L2 ioctls on Linux (zero ffmpeg
//! subprocess, event-driven Condvar instead of sleep polling).

use std::sync::{Arc, Condvar, Mutex};
use std::thread;

use anyhow::Result;

use serde::Serialize;

use crate::decode::rgba_to_i420;

/// Noob-friendly virtual camera readiness report for Linux, macOS, and Windows.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct VcamStatus {
    pub os: &'static str,
    pub ready: bool,
    pub device: String,
    pub summary: String,
    pub setup_command: String,
}

impl VirtualCamera {
    /// Inspect OS virtual camera driver availability with plain-English guidance.
    #[must_use]
    pub fn probe_status() -> VcamStatus {
        #[cfg(target_os = "linux")]
        {
            match Self::find_device("auto") {
                Ok(dev) => VcamStatus {
                    os: "linux",
                    ready: true,
                    device: dev.clone(),
                    summary: format!("Ready on {dev} — pick OpenCam in OBS, Zoom, Discord, or Chrome."),
                    setup_command: String::new(),
                },
                Err(_) => VcamStatus {
                    os: "linux",
                    ready: false,
                    device: String::new(),
                    summary: "Virtual camera kernel module isn't loaded yet. Click Enable or run this once:".into(),
                    setup_command: "sudo modprobe v4l2loopback card_label=OpenCam exclusive_caps=1".into(),
                },
            }
        }
        #[cfg(target_os = "windows")]
        {
            VcamStatus {
                os: "windows",
                ready: true,
                device: "OpenCam Virtual Camera".into(),
                summary:
                    "Uses built-in Windows 11 Virtual Camera (or Unity Capture on Windows 10)."
                        .into(),
                setup_command: String::new(),
            }
        }
        #[cfg(target_os = "macos")]
        {
            VcamStatus {
                os: "macos",
                ready: true,
                device: "OpenCam Camera Extension".into(),
                summary: "Enable OpenCam in System Settings → General → Login Items & Extensions → Camera Extensions.".into(),
                setup_command: "open x-apple.systempreferences:com.apple.LoginItems-Settings.extension".into(),
            }
        }
        #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
        {
            VcamStatus {
                os: "mobile",
                ready: false,
                device: String::new(),
                summary: "Virtual camera output runs on your PC.".into(),
                setup_command: String::new(),
            }
        }
    }
}

/// Latest-frame virtual camera sink.
pub struct VirtualCamera {
    device: String,
    shared: Arc<(Mutex<Slot>, Condvar)>,
    worker: Option<thread::JoinHandle<()>>,
}

struct Slot {
    rgba: Vec<u8>,
    width: u32,
    height: u32,
    pending: bool,
    stopped: bool,
}

impl std::fmt::Debug for VirtualCamera {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("VirtualCamera")
            .field("device", &self.device)
            .finish()
    }
}

impl VirtualCamera {
    /// Discover the preferred virtual camera device path (e.g. `/dev/video10` on Linux).
    pub fn find_device(requested: &str) -> Result<String> {
        #[cfg(target_os = "linux")]
        {
            linux_v4l2::find_device(requested)
        }
        #[cfg(not(target_os = "linux"))]
        {
            let _ = requested;
            anyhow::bail!("virtual camera auto-detect is Linux V4L2 in this build")
        }
    }

    /// Open a direct virtual camera writer on `requested` (`"auto"` picks the first v4l2loopback node).
    pub fn start(requested: &str, width: u32, height: u32) -> Result<Self> {
        let device = Self::find_device(requested)?;
        #[cfg(target_os = "linux")]
        let file = linux_v4l2::open_and_configure(&device, width, height)?;

        let shared = Arc::new((
            Mutex::new(Slot {
                rgba: Vec::new(),
                width,
                height,
                pending: false,
                stopped: false,
            }),
            Condvar::new(),
        ));

        let shared_bg = Arc::clone(&shared);
        let worker = thread::Builder::new()
            .name("opencam-vcam".into())
            .spawn(move || {
                #[cfg(target_os = "linux")]
                let mut file = file;
                let mut yuv: Vec<u8> = Vec::new();
                let mut local_rgba = Vec::new();
                let mut configured = (width, height);

                loop {
                    let (w, h) = {
                        let (lock, cv) = &*shared_bg;
                        let mut slot = lock.lock().expect("vcam lock poisoned");
                        while !slot.pending && !slot.stopped {
                            slot = cv.wait(slot).expect("vcam lock poisoned");
                        }
                        if slot.stopped {
                            break;
                        }
                        std::mem::swap(&mut local_rgba, &mut slot.rgba);
                        slot.pending = false;
                        (slot.width, slot.height)
                    };

                    if w < 2 || h < 2 || !w.is_multiple_of(2) || !h.is_multiple_of(2) {
                        continue;
                    }
                    #[cfg(target_os = "linux")]
                    {
                        if configured != (w, h) {
                            if linux_v4l2::set_format(&file, w, h).is_ok() {
                                configured = (w, h);
                            } else {
                                continue;
                            }
                        }
                        rgba_to_i420(&local_rgba, w, h, &mut yuv);
                        use std::io::Write as _;
                        if file.write_all(&yuv).is_err() {
                            break;
                        }
                    }
                    #[cfg(not(target_os = "linux"))]
                    {
                        let _ = (&mut configured, &mut yuv, rgba_to_i420);
                        break;
                    }
                }
            })?;

        Ok(Self {
            device,
            shared,
            worker: Some(worker),
        })
    }

    /// Active virtual camera device path.
    #[must_use]
    pub fn device(&self) -> &str {
        &self.device
    }

    /// Offer the latest RGBA frame to the virtual camera without blocking the caller.
    pub fn offer(&self, rgba: &[u8], width: u32, height: u32) {
        let (lock, cv) = &*self.shared;
        let mut slot = lock.lock().expect("vcam lock poisoned");
        slot.rgba.clear();
        slot.rgba.extend_from_slice(rgba);
        slot.width = width;
        slot.height = height;
        slot.pending = true;
        cv.notify_one();
    }
}

impl Drop for VirtualCamera {
    fn drop(&mut self) {
        let (lock, cv) = &*self.shared;
        {
            let mut slot = lock.lock().expect("vcam lock poisoned");
            slot.stopped = true;
            cv.notify_one();
        }
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

#[cfg(target_os = "linux")]
mod linux_v4l2 {
    use std::fs::{File, OpenOptions};
    use std::os::fd::AsRawFd;
    use std::path::Path;

    use anyhow::{Context, Result, bail, ensure};

    // Linux V4L2 constants for VIDIOC_S_FMT + V4L2_BUF_TYPE_VIDEO_OUTPUT + YU12 (YUV420p).
    const V4L2_BUF_TYPE_VIDEO_OUTPUT: u32 = 2;
    const V4L2_FIELD_NONE: u32 = 1;
    const V4L2_PIX_FMT_YUV420: u32 = u32::from_le_bytes(*b"YU12");
    // _IOWR('V', 5, struct v4l2_format) on 64-bit Linux where sizeof(v4l2_format) == 208.
    const VIDIOC_S_FMT: libc::c_ulong = 0xC0D0_5605;

    #[repr(C)]
    #[derive(Clone, Copy)]
    struct V4l2PixFormat {
        width: u32,
        height: u32,
        pixelformat: u32,
        field: u32,
        bytesperline: u32,
        sizeimage: u32,
        colorspace: u32,
        priv_field: u32,
        flags: u32,
        ycbcr_enc: u32,
        quantization: u32,
        xfer_func: u32,
    }

    #[repr(C)]
    union V4l2FmtUnion {
        pix: V4l2PixFormat,
        raw: [u8; 200],
    }

    #[repr(C, align(8))]
    struct V4l2Format {
        kind: u32,
        _pad: u32,
        fmt: V4l2FmtUnion,
    }

    const _: () = assert!(std::mem::size_of::<V4l2Format>() == 208);

    pub(super) fn find_device(requested: &str) -> Result<String> {
        let is_virtual = |name: &str| {
            std::fs::canonicalize(Path::new("/sys/class/video4linux").join(name))
                .is_ok_and(|p| p.starts_with("/sys/devices/virtual"))
        };
        let label = |name: &str| {
            std::fs::read_to_string(format!("/sys/class/video4linux/{name}/name"))
                .unwrap_or_default()
                .to_ascii_lowercase()
        };

        if requested.is_empty() || requested == "auto" {
            let mut nodes: Vec<String> = std::fs::read_dir("/sys/class/video4linux")
                .into_iter()
                .flatten()
                .flatten()
                .map(|e| e.file_name().to_string_lossy().into_owned())
                .filter(|n| is_virtual(n))
                .collect();
            nodes.sort_by_key(|n| {
                let l = label(n);
                (
                    !(l.contains("opencam") || l.contains("loopback")),
                    n.clone(),
                )
            });
            if let Some(first) = nodes.first() {
                return Ok(format!("/dev/{first}"));
            }
            bail!(
                "No v4l2loopback device found. Run: sudo modprobe v4l2loopback card_label=OpenCam exclusive_caps=1"
            );
        }

        ensure!(
            requested.starts_with("/dev/video")
                && requested.len() > 10
                && requested[10..].bytes().all(|b| b.is_ascii_digit()),
            "expected a /dev/videoN path"
        );
        ensure!(
            is_virtual(&requested[5..]),
            "{requested} is not a virtual v4l2loopback device"
        );
        Ok(requested.to_owned())
    }

    pub(super) fn open_and_configure(device: &str, width: u32, height: u32) -> Result<File> {
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .open(device)
            .with_context(|| format!("opening {device}"))?;
        set_format(&file, width, height)?;
        Ok(file)
    }

    pub(super) fn set_format(file: &File, width: u32, height: u32) -> Result<()> {
        let mut fmt = V4l2Format {
            kind: V4L2_BUF_TYPE_VIDEO_OUTPUT,
            _pad: 0,
            fmt: V4l2FmtUnion { raw: [0u8; 200] },
        };
        fmt.fmt.pix = V4l2PixFormat {
            width,
            height,
            pixelformat: V4L2_PIX_FMT_YUV420,
            field: V4L2_FIELD_NONE,
            bytesperline: width,
            sizeimage: width * height * 3 / 2,
            colorspace: 0,
            priv_field: 0,
            flags: 0,
            ycbcr_enc: 0,
            quantization: 0,
            xfer_func: 0,
        };
        // SAFETY: `fmt` is a valid, properly aligned 208-byte `v4l2_format` passed to `VIDIOC_S_FMT`
        // on an open V4L2 file descriptor.
        let rc = unsafe { libc::ioctl(file.as_raw_fd(), VIDIOC_S_FMT, &mut fmt) };
        if rc < 0 {
            return Err(std::io::Error::last_os_error())
                .context("VIDIOC_S_FMT(YUV420) failed on v4l2loopback device");
        }
        Ok(())
    }
}
