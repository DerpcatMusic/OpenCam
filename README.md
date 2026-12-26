<div align="center">
  <img src="assets/opencam-512.png" alt="OpenCam" width="84" height="84">
  <h1>OpenCam</h1>
  <p><strong>Turn your phone into a studio-grade PC webcam over Wi-Fi, Tailscale, or USB.</strong><br>
  4K open-gate · HEVC / AV1 / H.264 · 10 WGSL GPU shaders · QUIC TLS 1.3 · Zero cloud, zero account.</p>

  <p>
    <a href="https://github.com/DerpcatMusic/OpenCam/releases/latest"><img src="https://img.shields.io/github/v/release/DerpcatMusic/OpenCam?style=flat-square&colorA=1b1b1b&colorB=5681ff" alt="Latest release"></a>
    <a href="https://github.com/DerpcatMusic/OpenCam/releases"><img src="https://img.shields.io/github/downloads/DerpcatMusic/OpenCam/total?style=flat-square&colorA=1b1b1b&colorB=5681ff" alt="Total downloads"></a>
    <a href="https://github.com/DerpcatMusic/OpenCam/stargazers"><img src="https://img.shields.io/github/stars/DerpcatMusic/OpenCam?style=flat-square&colorA=1b1b1b&colorB=5681ff" alt="GitHub stars"></a>
    <a href="https://github.com/DerpcatMusic/OpenCam/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/DerpcatMusic/OpenCam/ci.yml?branch=main&style=flat-square&colorA=1b1b1b&label=CI" alt="CI status"></a>
    <a href="LICENSE"><img src="https://img.shields.io/github/license/DerpcatMusic/OpenCam?style=flat-square&colorA=1b1b1b&colorB=5681ff" alt="MIT license"></a>
    <a href="https://discord.gg/7hpCbGasQa"><img src="https://img.shields.io/badge/Discord-Matari_Audio-5681ff?style=flat-square&colorA=1b1b1b&logo=discord&logoColor=white" alt="Discord"></a>
  </p>

  <p>
    <a href="https://github.com/DerpcatMusic/OpenCam/releases/latest"><img src="assets/btn-download-flat.svg" alt="Download OpenCam" height="42"></a>&nbsp;
    <a href="https://www.patreon.com/derpcatmusic"><picture><source media="(prefers-color-scheme: dark)" srcset="assets/btn-patreon-dark.svg"><img src="assets/btn-patreon-light.svg" alt="Patreon" height="42"></picture></a>
  </p>

  <p>
    <a href="#download">Download</a> ·
    <a href="#quick-start">Quick start</a> ·
    <a href="#features">Features</a> ·
    <a href="#build-from-source">Build from source</a> ·
    <a href="https://discord.gg/7hpCbGasQa">Discord</a>
  </p>
</div>

---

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
