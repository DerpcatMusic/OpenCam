//! Clean v2 binary framing and typed state/control protocol shared across all platforms.

use anyhow::{Result, bail, ensure};
use bytemuck::{Pod, Zeroable};
use serde::{Deserialize, Serialize};

/// Default QUIC UDP port for OpenCam v2 streams.
pub const DEFAULT_PORT: u16 = 4938;
/// ALPN protocol identifier for OpenCam v2 QUIC sessions.
pub const ALPN: &[u8] = b"opencam/2";
/// Magic prefix for binary video packets (`OC2\0`).
pub const MAGIC: [u8; 4] = *b"OC2\0";
/// Binary frame header size in bytes.
pub const FRAME_HEADER_LEN: usize = 32;
/// Maximum allowed video payload per frame (16 MiB).
pub const MAX_FRAME_BYTES: usize = 16 * 1024 * 1024;
/// Maximum allowed frame dimension on either axis.
pub const MAX_DIMENSION: u32 = 8192;

/// Video wire codec identifier.
#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum Codec {
    /// Hardware H.264 Annex-B access unit.
    #[default]
    H264 = 1,
    /// Hardware HEVC (H.265) Annex-B access unit.
    Hevc = 2,
    /// Uncompressed tightly-packed RGBA8888 (for local/test/raw).
    Rgba = 3,
    /// Uncompressed tightly-packed I420 (YUV420p).
    I420 = 4,
    /// Hardware AV1 OBU access unit.
    Av1 = 5,
}

impl Codec {
    /// Decode a wire byte into a [`Codec`].
    pub fn from_wire(byte: u8) -> Result<Self> {
        match byte {
            1 => Ok(Self::H264),
            2 => Ok(Self::Hevc),
            3 => Ok(Self::Rgba),
            4 => Ok(Self::I420),
            5 => Ok(Self::Av1),
            other => bail!("unknown codec id {other}"),
        }
    }
}

/// Bitflags carried on each video packet header.
pub mod flags {
    /// Access unit is an IDR/keyframe (contains SPS/PPS/VPS config).
    pub const KEYFRAME: u8 = 1 << 0;
    /// Frame is mirrored horizontally.
    pub const MIRRORED: u8 = 1 << 1;
}

/// Compact 32-byte big-endian video frame header sent over QUIC streams/datagrams.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FrameHeader {
    pub codec: Codec,
    pub flags: u8,
    /// Quarter-turns clockwise (`0`, `1` = 90°, `2` = 180°, `3` = 270°).
    pub rotation: u8,
    pub seq: u32,
    pub pts_us: u64,
    pub width: u16,
    pub height: u16,
    pub payload_len: u32,
}

impl FrameHeader {
    /// Encode header into a fixed 32-byte big-endian array.
    #[must_use]
    pub fn to_bytes(&self) -> [u8; FRAME_HEADER_LEN] {
        let mut out = [0u8; FRAME_HEADER_LEN];
        out[0..4].copy_from_slice(&MAGIC);
        out[4] = self.codec as u8;
        out[5] = self.flags;
        out[6] = self.rotation & 3;
        out[7] = 0;
        out[8..12].copy_from_slice(&self.seq.to_be_bytes());
        out[12..20].copy_from_slice(&self.pts_us.to_be_bytes());
        out[20..22].copy_from_slice(&self.width.to_be_bytes());
        out[22..24].copy_from_slice(&self.height.to_be_bytes());
        out[24..28].copy_from_slice(&self.payload_len.to_be_bytes());
        // Bytes 28..32 reserved (0)
        out
    }

    /// Decode and validate a 32-byte big-endian header.
    pub fn from_bytes(buf: &[u8]) -> Result<Self> {
        ensure!(buf.len() >= FRAME_HEADER_LEN, "truncated frame header");
        ensure!(buf[0..4] == MAGIC, "invalid frame magic");
        let codec = Codec::from_wire(buf[4])?;
        let flags = buf[5];
        let rotation = buf[6] & 3;
        let seq = u32::from_be_bytes(buf[8..12].try_into()?);
        let pts_us = u64::from_be_bytes(buf[12..20].try_into()?);
        let width = u16::from_be_bytes(buf[20..22].try_into()?);
        let height = u16::from_be_bytes(buf[22..24].try_into()?);
        let payload_len = u32::from_be_bytes(buf[24..28].try_into()?);
        ensure!(
            width > 0
                && height > 0
                && u32::from(width) <= MAX_DIMENSION
                && u32::from(height) <= MAX_DIMENSION,
            "invalid frame dimensions {width}x{height}"
        );
        ensure!(
            (payload_len as usize) <= MAX_FRAME_BYTES,
            "frame payload {payload_len} exceeds limit"
        );
        Ok(Self {
            codec,
            flags,
            rotation,
            seq,
            pts_us,
            width,
            height,
            payload_len,
        })
    }
}

/// Real-time GPU look & scope parameters shared verbatim with WGSL and Flutter FFI.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, Pod, Zeroable)]
pub struct LookParams {
    /// Exposure stops (`-2.0..=2.0`, default `0.0`).
    pub exposure: f32,
    /// Contrast multiplier (`0.5..=1.8`, default `1.0`).
    pub contrast: f32,
    /// Saturation multiplier (`0.0..=2.0`, default `1.0`).
    pub saturation: f32,
    /// Color warmth shift (`-1.0..=1.0`, default `0.0`).
    pub warmth: f32,
    /// Green-magenta tint shift (`-1.0..=1.0`, default `0.0`).
    pub tint: f32,
    /// Unsharp mask strength (`0.0..=1.5`, default `0.0`).
    pub sharpen: f32,
    /// Radial vignette strength (`0.0..=1.0`, default `0.0`).
    pub vignette: f32,
    /// Barrel/pincushion lens distortion (`-0.5..=0.5`, default `0.0`).
    pub distortion: f32,
    /// Focus peaking overlay strength (`0.0` off, `> 0.0` on).
    pub peaking: f32,
    /// Overexposure zebra threshold (`0.0` off, e.g. `0.92` on).
    pub zebra: f32,
    /// Horizontal mirror (`0.0` or `1.0`).
    pub mirror: f32,
    /// Quarter-turns clockwise (`0.0`, `1.0`, `2.0`, `3.0`).
    pub rotation: f32,
}

impl Default for LookParams {
    fn default() -> Self {
        Self {
            exposure: 0.0,
            contrast: 1.0,
            saturation: 1.0,
            warmth: 0.0,
            tint: 0.0,
            sharpen: 0.0,
            vignette: 0.0,
            distortion: 0.0,
            peaking: 0.0,
            zebra: 0.0,
            mirror: 0.0,
            rotation: 0.0,
        }
    }
}

impl LookParams {
    /// Returns true when all visual shader adjustments are neutral.
    #[must_use]
    pub fn is_identity(&self) -> bool {
        (self.exposure).abs() < 1e-4
            && (self.contrast - 1.0).abs() < 1e-4
            && (self.saturation - 1.0).abs() < 1e-4
            && self.warmth.abs() < 1e-4
            && self.tint.abs() < 1e-4
            && self.sharpen.abs() < 1e-4
            && self.vignette.abs() < 1e-4
            && self.distortion.abs() < 1e-4
            && self.peaking <= 1e-4
            && self.zebra <= 1e-4
            && self.mirror < 0.5
            && (self.rotation as i32).rem_euclid(4) == 0
    }
}

/// Camera capture settings synchronized bidirectionally between phone and desktop.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CameraSettings {
    pub lens_id: String,
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    pub codec: Codec,
    pub bitrate_kbps: u32,
    pub zoom: f32,
    pub torch: bool,
    pub auto_exposure: bool,
    pub iso: u32,
    pub shutter_us: u32,
    pub auto_focus: bool,
    pub focus_distance: f32,
    pub stabilization: bool,
    /// When true, stream the lens's full uncropped open-gate sensor aspect/resolution.
    #[serde(default)]
    pub full_sensor: bool,
}

impl Default for CameraSettings {
    fn default() -> Self {
        Self {
            lens_id: "0".into(),
            width: 1920,
            height: 1080,
            fps: 60,
            codec: Codec::Hevc,
            bitrate_kbps: 14_000,
            zoom: 1.0,
            torch: false,
            auto_exposure: true,
            iso: 200,
            shutter_us: 16_666,
            auto_focus: true,
            focus_distance: 0.0,
            stabilization: true,
            full_sensor: false,
        }
    }
}

/// Lens & native sensor metadata advertised by the phone camera engine.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LensInfo {
    pub id: String,
    pub label: String,
    pub facing: String,
    pub focal_mm: f32,
    pub max_zoom: f32,
    #[serde(default)]
    pub sensor_width: u32,
    #[serde(default)]
    pub sensor_height: u32,
    #[serde(default)]
    pub max_fps: u32,
    #[serde(default)]
    pub supported_sizes: Vec<[u32; 2]>,
}

/// Control messages sent over the prioritized QUIC bidirectional stream.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ControlMessage {
    Hello {
        device_name: String,
        token: String,
        lenses: Vec<LensInfo>,
        settings: CameraSettings,
    },
    AuthResult {
        ok: bool,
        reason: Option<String>,
    },
    UpdateSettings {
        settings: CameraSettings,
    },
    UpdateLook {
        look: LookParams,
    },
    RequestKeyframe,
    Ping {
        sent_us: u64,
    },
    Pong {
        sent_us: u64,
    },
}

/// Live telemetry snapshot exposed to the UI.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Telemetry {
    pub connected: bool,
    pub mode: String,
    pub peer_name: String,
    pub peer_addr: String,
    pub width: u32,
    pub height: u32,
    pub fps: f32,
    pub rtt_ms: f32,
    pub bitrate_mbps: f32,
    pub frames_received: u64,
    pub frames_dropped: u64,
    pub gpu_backend: String,
    pub vcam_active: bool,
    pub vcam_device: String,
    pub last_error: String,
    #[serde(default)]
    pub lenses: Vec<LensInfo>,
    #[serde(default)]
    pub active_settings: Option<CameraSettings>,
}

/// Discovered OpenCam v2 peer on LAN / Tailscale / USB.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DiscoveredPeer {
    pub name: String,
    pub host: String,
    pub port: u16,
    pub fingerprint: String,
    pub transport: String,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frame_header_round_trip() {
        let hdr = FrameHeader {
            codec: Codec::Hevc,
            flags: flags::KEYFRAME | flags::MIRRORED,
            rotation: 3,
            seq: 42,
            pts_us: 1_234_567_890,
            width: 1920,
            height: 1080,
            payload_len: 65_536,
        };
        let encoded = hdr.to_bytes();
        let decoded = FrameHeader::from_bytes(&encoded).expect("valid header");
        assert_eq!(decoded, hdr);
    }

    #[test]
    fn frame_header_rejects_bad_magic_and_oversized_payload() {
        let mut bytes = [0u8; FRAME_HEADER_LEN];
        assert!(FrameHeader::from_bytes(&bytes).is_err());

        bytes[0..4].copy_from_slice(&MAGIC);
        bytes[4] = Codec::H264 as u8;
        bytes[20..22].copy_from_slice(&1920u16.to_be_bytes());
        bytes[22..24].copy_from_slice(&1080u16.to_be_bytes());
        bytes[24..28].copy_from_slice(&((MAX_FRAME_BYTES as u32) + 1).to_be_bytes());
        assert!(FrameHeader::from_bytes(&bytes).is_err());
    }

    #[test]
    fn look_params_identity_check() {
        let mut look = LookParams::default();
        assert!(look.is_identity());
        look.exposure = 0.25;
        assert!(!look.is_identity());
    }
}
