//! Shared OpenCam v2 core engine: QUIC transport, mDNS/QR discovery, low-latency decode,
//! unified WGSL GPU shader grading, direct V4L2 virtual camera, and C-ABI FFI.

pub mod decode;
pub mod discover;
pub mod engine;
pub mod ffi;
pub mod gpu;
pub mod proto;
pub mod quic;
pub mod vcam;

pub use engine::Engine;
pub use proto::{CameraSettings, Codec, DiscoveredPeer, LookParams, Telemetry};
