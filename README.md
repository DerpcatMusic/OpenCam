<p align="center">
  <img src="assets/opencam-512.png" width="136" height="136" alt="OpenCam Icon" />
</p>

<h1 align="center">OpenCam</h1>

<p align="center">
  <strong>Open-source, studio-grade phone-to-PC webcam.</strong><br/>
  Zero cloud. Zero accounts. Instant QR scan or USB. Built on Rust + Flutter + WGSL GPU shaders.
</p>

<p align="center">
  <a href="https://github.com/DerpcatMusic/OpenCam/actions/workflows/ci.yml">
    <img src="https://github.com/DerpcatMusic/OpenCam/actions/workflows/ci.yml/badge.svg" alt="CI" />
  </a>
  <a href="https://github.com/DerpcatMusic/OpenCam/releases/latest">
    <img src="https://img.shields.io/github/v/release/DerpcatMusic/OpenCam?label=Download&color=2680EB" alt="Latest Release" />
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/license-MIT-2D9D78" alt="MIT License" />
  </a>
</p>

---

## Download

Grab the latest prebuilt binary for your OS from **[GitHub Releases](https://github.com/DerpcatMusic/OpenCam/releases/latest)**:

| Platform | Binary | Install |
| --- | --- | --- |
| **Windows (x64)** | `OpenCam-windows-x86_64.zip` | Unzip and double-click `opencam.exe` |
| **macOS (Apple Silicon)** | `OpenCam-macos-arm64.dmg` | Open DMG and drag **OpenCam** to Applications |
| **Linux (x64)** | `OpenCam-linux-x86_64.tar.gz` | Extract and run `./install-desktop.sh` (or `./opencam`) |
| **Android (ARM64)** | `OpenCam-android-arm64.apk` | Install APK on your phone |

---

## 3-Step Quick Start (No IP Typing Required)

1. **Open OpenCam on your PC** — a scannable QR code appears immediately (carrying both your Wi-Fi LAN and Tailscale addresses).
2. **Open OpenCam on your phone** — tap **Scan PC Code** (or plug in a USB cable and click **Connect USB Phone** on PC).
3. **Click Virtual Cam** — pick **OpenCam** in OBS, Zoom, Discord, Google Meet, or any browser.

---

## Why OpenCam

- **Simple by default, Pro on demand:** Start in **Simple** mode (1-click presets, quality tiles, mirror/zoom, instant virtual cam) or flip the top-bar toggle to **Pro** for Camo-grade manual studio controls.
- **Full-Sensor Open Gate & Custom Resolutions:** Stream your phone's full uncropped sensor (`4:3` open gate), pick any native lens (`Ultra-Wide`, `Wide`, `Telephoto`, `Front`) and native Camera2 sensor mode, or type any custom `W × H` resolution (`9:16`, `1:1`, `1440p`, `4K`).
- **HEVC, AV1 & H.264 over QUIC (TLS 1.3):** Pinned ECDSA SHA-256 certificates, zero TCP head-of-line blocking, 0-RTT reconnect, automatic LAN + Tailscale + USB (`adb forward`) transport.
- **Real-Time WGSL GPU Shaders:** Single-pass Vulkan / Metal / DX12 compute grading (Exposure, Contrast, Saturation, Temperature, Tint, Sharpen, Vignette, Lens Distortion, Focus Peaking, Zebra 92%) with per-parameter reset buttons and instant presets.
- **Native Zero-Copy Performance:** Shared Rust engine (`core/`) bound directly via lean `dart:ffi` + native GPU texture bridges (`FlPixelBufferTexture` on Linux, `CVPixelBuffer` Metal on macOS, `PixelBufferTexture` on Windows, Camera2 `SurfaceTexture` + hardware `MediaCodec` + JNI on Android).

---

## Build from Source

### Prerequisites
- Rust (`stable`), Flutter (`stable`), and FFmpeg dev libraries (`libavcodec`, `libavformat`, `libavutil`, `libswscale`, `libclang`).

### Linux Desktop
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

### Linux Virtual Camera (One-Time)
```bash
sudo modprobe v4l2loopback card_label=OpenCam exclusive_caps=1
```

---

## License

MIT — see [LICENSE](LICENSE).
