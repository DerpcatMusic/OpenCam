<picture>
  <source media="(prefers-color-scheme: light)" srcset="assets/hero-light.svg">
  <img src="assets/hero-dark.svg" alt="OpenCam. Your phone, as a studio PC webcam." width="100%">
</picture>

<p align="center">
  Use your phone as a desktop webcam over Wi-Fi, Tailscale, or USB. No cloud and no account.<br/>
  Built with Rust, Flutter, and WGSL GPU shaders.
</p>

<p align="center">
  <a href="https://github.com/DerpcatMusic/OpenCam/releases/latest"><strong>Download</strong></a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#features">Features</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="LICENSE">MIT License</a>
</p>

<!-- derpcat-support -->
<p align="center">
  <a href="https://www.patreon.com/derpcatmusic">
    <img src=".github/support-derpcat.svg" alt="Donate on Patreon" width="440">
  </a>
</p>
<!-- /derpcat-support -->

## Download

Get the latest prebuilt binary from [GitHub Releases](https://github.com/DerpcatMusic/OpenCam/releases/latest):

| Platform | Binary | Install |
| --- | --- | --- |
| **Windows (x64)** | `OpenCam-windows-x86_64.zip` | Unzip and run `opencam.exe` |
| **macOS (Apple Silicon)** | `OpenCam-macos-arm64.dmg` | Open the DMG and drag **OpenCam** to Applications |
| **Linux (x64)** | `OpenCam-linux-x86_64.tar.gz` | Extract and run `./install-desktop.sh` (or `./opencam`) |
| **Android (ARM64)** | `OpenCam-android-arm64.apk` | Install the APK on your phone |

## Quick start

1. **Open OpenCam on your PC.** A QR code appears with your Wi-Fi LAN and Tailscale addresses.
2. **Open OpenCam on your phone.** Tap **Scan PC Code**, or plug in a USB cable and click **Connect USB Phone** on PC.
3. **Click Virtual Cam.** Pick **OpenCam** in OBS, Zoom, Discord, Google Meet, or your browser.

## Features

- **Simple and Pro modes:** Start in **Simple** mode for presets, quality tiles, mirror/zoom, and virtual cam, or switch to **Pro** for manual camera controls.
- **Full-sensor open gate and native lenses:** Stream your phone's full uncropped `4:3` sensor, pick `Ultra-Wide`, `Wide`, `Telephoto`, or `Front` lenses and native Camera2 modes, or set custom `W × H` resolutions (`9:16`, `1:1`, `1440p`, `4K`).
- **HEVC, AV1, and H.264 over QUIC (TLS 1.3):** Pinned ECDSA SHA-256 certificates, 0-RTT reconnect, and automatic LAN, Tailscale, or USB (`adb forward`) transport.
- **WGSL GPU grading:** Single-pass Vulkan, Metal, and DX12 compute shaders for Exposure, Contrast, Saturation, Temperature, Tint, Sharpen, Vignette, Lens Distortion, Focus Peaking, and Zebra 92%.
- **Native GPU texture bridges:** Shared Rust core (`core/`) bound via `dart:ffi` to `FlPixelBufferTexture` (Linux), `CVPixelBuffer` Metal (macOS), `PixelBufferTexture` (Windows), and Camera2 `SurfaceTexture` + `MediaCodec` (Android).

## Build from source

### Prerequisites
- Rust (`stable`), Flutter (`stable`), and FFmpeg dev libraries (`libavcodec`, `libavformat`, `libavutil`, `libswscale`, `libclang`).

### Linux desktop
```bash
cargo build -p opencam-core --release
mkdir -p app/linux/libs && cp target/release/libopencam_core.so app/linux/libs/
cd app && flutter build linux --release
cd .. && bash scripts/install-linux.sh
```

### Android (ARM64 APK)
```bash
rustup target add aarch64-linux-android
bash scripts/build-android.sh
```

### Linux virtual camera (one-time)
```bash
sudo modprobe v4l2loopback card_label=OpenCam exclusive_caps=1
```

## License

MIT — see [LICENSE](LICENSE).
