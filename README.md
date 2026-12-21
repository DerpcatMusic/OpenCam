# OpenCam v2

**Fast, calm, cross-platform phone-to-desktop studio webcam.**  
Rebuilt from scratch on a shared Rust engine (`opencam-core`) + Flutter (Impeller) UI — less LOC, zero bridge bloat, real GPU shaders, QUIC transport, and direct virtual camera output.

## Architecture

- **`core/` (`opencam-core`, Rust)** — Shared across all platforms via lean C-ABI `dart:ffi` (zero codegen):
  - **QUIC (TLS 1.3)** via `quinn` with pinned ECDSA SHA-256 fingerprints — independent streams/datagrams per frame (zero TCP head-of-line blocking), 0-RTT reconnect, connection migration across Wi-Fi / Tailscale / USB (`adb forward`).
  - **Unified WGSL GPU shader (`core/src/shaders/grade.wgsl`)** via `wgpu` (Vulkan / Metal / DX12) with pooled buffers: exposure, contrast, saturation, warmth, tint, sharpen, vignette, lens distortion, rotate/mirror, focus peaking, and zebra.
  - **Direct Linux V4L2 virtual camera (`core/src/vcam.rs`)** — writes YUV420 directly via `VIDIOC_S_FMT` ioctl to `/dev/videoN` with an event-driven `Condvar` (no `ffmpeg` subprocess, no sleep polling).
- **`app/` (Flutter)** — Single calm, preview-first UI for Linux, Android, iOS, macOS, and Windows:
  - **95% viewfinder canvas** backed by zero-copy native external textures (`FlPixelBufferTexture` on Linux, Camera2 `SurfaceTexture` on Android) + live Impeller fragment shader (`app/shaders/opencam_preview.frag`).
  - **4 clean tabs:** **Looks**, **Camera**, **Scopes**, **Connect**.
  - **Android native Camera2 + Hardware MediaCodec H.264** (`CameraPlugin.kt`) pushing encoded access units directly into Rust's QUIC host over JNI with zero Dart frame copies.

## Build & Run

### Linux Desktop
```bash
cargo build -p opencam-core --release
mkdir -p app/linux/libs && cp target/release/libopencam_core.so app/linux/libs/
cd app && flutter run -d linux
```

### Android (ARM64 APK)
```bash
bash scripts/build-android.sh
```

### Virtual Camera (Linux)
```bash
sudo modprobe v4l2loopback card_label=OpenCam exclusive_caps=1
```
