<picture>
  <source media="(prefers-color-scheme: light)" srcset="assets/hero-light.svg">
  <img src="assets/hero-dark.svg" alt="OpenCam. Your phone, as a studio PC webcam." width="100%">
</picture>

<p align="center">
  <strong>Use your phone as a studio PC webcam over Wi-Fi, Tailscale, or USB — no cloud, no account.</strong><br>
  <a href="https://github.com/DerpcatMusic/OpenCam/releases/latest"><strong>Releases</strong></a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#features">Features</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="https://discord.gg/7hpCbGasQa">Discord</a>
</p>

<p align="center">
  <a href="https://github.com/DerpcatMusic/OpenCam/releases/latest"><img src="https://img.shields.io/github/v/release/DerpcatMusic/OpenCam?style=flat&colorA=222222&colorB=8a9de0" alt="Latest release"></a>
  <a href="https://github.com/DerpcatMusic/OpenCam/releases"><img src="https://img.shields.io/github/downloads/DerpcatMusic/OpenCam/total?style=flat&colorA=222222&colorB=5dd6b4" alt="Total downloads"></a>
  <a href="https://github.com/DerpcatMusic/OpenCam/stargazers"><img src="https://img.shields.io/github/stars/DerpcatMusic/OpenCam?style=flat&colorA=222222&colorB=f5b85c" alt="GitHub stars"></a>
  <a href="https://github.com/DerpcatMusic/OpenCam/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/DerpcatMusic/OpenCam/ci.yml?branch=main&style=flat&colorA=222222&label=CI" alt="CI status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/DerpcatMusic/OpenCam?style=flat&colorA=222222&colorB=90a2dd" alt="MIT license"></a>
  <a href="https://discord.gg/7hpCbGasQa"><img src="https://img.shields.io/badge/Discord-Matari_Audio-5865F2?style=flat&colorA=222222&logo=discord&logoColor=white" alt="Discord"></a>
</p>

<p align="center">
  <a href="https://github.com/DerpcatMusic/OpenCam/releases/latest"><img src="assets/btn-download.svg" alt="Download OpenCam" height="54"></a>&nbsp;
  <a href="https://discord.gg/7hpCbGasQa"><img src="assets/btn-discord.svg" alt="Join Discord" height="54"></a>&nbsp;
  <a href="https://www.patreon.com/derpcatmusic"><img src="assets/btn-support.svg" alt="Support on Patreon" height="54"></a>
</p>

<p align="center">
  <strong>4 platforms</strong> · <strong>3 codecs (HEVC, AV1, H.264)</strong> · <strong>10 GPU shader controls</strong> · <strong>QUIC TLS 1.3</strong> · <strong>0 cloud</strong>
</p>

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

<details id="features">
<summary><strong>Features — Simple &amp; Pro modes, open-gate lenses, QUIC transport, WGSL GPU grading</strong></summary>

- **Simple and Pro modes:** Start in **Simple** mode for presets, quality tiles, mirror/zoom, and virtual cam, or switch to **Pro** for manual camera controls.
- **Full-sensor open gate and native lenses:** Stream your phone's full uncropped `4:3` sensor, pick `Ultra-Wide`, `Wide`, `Telephoto`, or `Front` lenses and native Camera2 modes, or set custom `W × H` resolutions (`9:16`, `1:1`, `1440p`, `4K`).
- **HEVC, AV1, and H.264 over QUIC (TLS 1.3):** Pinned ECDSA SHA-256 certificates, 0-RTT reconnect, and automatic LAN, Tailscale, or USB (`adb forward`) transport.
- **WGSL GPU grading:** Single-pass Vulkan, Metal, and DX12 compute shader (`core/src/shaders/grade.wgsl`) for Exposure, Contrast, Saturation, Temperature, Tint, Sharpen, Vignette, Lens Distortion, Focus Peaking, and Zebra 92%.
- **Native GPU texture bridges:** Shared Rust core (`core/`) bound via `dart:ffi` to `FlPixelBufferTexture` (Linux), `CVPixelBuffer` Metal (macOS), `PixelBufferTexture` (Windows), and Camera2 `SurfaceTexture` + `MediaCodec` (Android).

</details>

<details id="build-from-source">
<summary><strong>Build from source — Linux desktop, Android APK &amp; v4l2loopback setup</strong></summary>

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

</details>

---

<sub>MIT License — see [LICENSE](LICENSE).</sub>
