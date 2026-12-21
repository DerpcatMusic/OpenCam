//! High-level OpenCam v2 engine: shared latest-frame buffer, QUIC client/server, GPU grading,
//! direct virtual camera sink, discovery, and animated studio test feed.

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use anyhow::Result;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::runtime::Runtime;
use tokio::sync::{Notify, mpsc};

use crate::decode::VideoDecoder;
use crate::discover::{
    Discovery, PairingLink, detect_adb_usb_device, local_ipv4_addrs, setup_adb_usb,
};
use crate::gpu::ShaderPipeline;
use crate::proto::{
    CameraSettings, Codec, ControlMessage, DEFAULT_PORT, DiscoveredPeer, FrameHeader, LensInfo,
    LookParams, Telemetry, flags,
};
use crate::quic::{
    Identity, bind_server, connect_client, parse_addr, read_control, recv_video_frame,
    send_video_frame, write_control,
};
use crate::vcam::VirtualCamera;

/// Latest processed RGBA8888 frame ready for zero-copy read by Flutter's native texture plugin.
#[derive(Debug, Default)]
pub struct FrameBuffer {
    pub width: u32,
    pub height: u32,
    pub seq: u64,
    pub rgba: Vec<u8>,
}

/// Optional callback invoked on frame updates so the native Flutter texture marks itself available.
pub type FrameNotifyFn = extern "C" fn(*mut std::ffi::c_void);

#[derive(Clone, Copy)]
struct NotifyCallback {
    func: FrameNotifyFn,
    ctx: *mut std::ffi::c_void,
}

// SAFETY: The Flutter texture notifier (`fl_texture_registrar_mark_external_texture_frame_available`)
// is documented thread-safe on Linux/macOS/Windows/Android.
unsafe impl Send for NotifyCallback {}
// SAFETY: Callback pointer and user data are immutable once registered and unregistered on drop.
unsafe impl Sync for NotifyCallback {}

/// Encoded video access unit submitted by a mobile hardware encoder.
#[derive(Debug)]
pub struct HostFrame {
    pub codec: Codec,
    pub width: u16,
    pub height: u16,
    pub rotation: u8,
    pub keyframe: bool,
    pub pts_us: u64,
    pub payload: Vec<u8>,
}

type VideoFrameSender = Arc<Mutex<Option<mpsc::Sender<(FrameHeader, Vec<u8>)>>>>;

struct SessionHandle {
    stop: Arc<AtomicBool>,
    cancel: Arc<Notify>,
}

/// Core OpenCam v2 runtime owned across the FFI boundary.
pub struct Engine {
    rt: Runtime,
    identity: Identity,
    discovery: Discovery,
    look: Arc<RwLock<LookParams>>,
    settings: Arc<RwLock<CameraSettings>>,
    local_lenses: Arc<RwLock<Vec<LensInfo>>>,
    telemetry: Arc<Mutex<Telemetry>>,
    frame: Arc<Mutex<FrameBuffer>>,
    frame_seq: Arc<AtomicU64>,
    notify: Arc<Mutex<Option<NotifyCallback>>>,
    vcam: Arc<Mutex<Option<VirtualCamera>>>,
    stop_flag: Arc<AtomicBool>,
    session_stop: Arc<Mutex<Option<SessionHandle>>>,
    control_tx: Arc<Mutex<Option<mpsc::UnboundedSender<ControlMessage>>>>,
    phone_video_tx: VideoFrameSender,
    shader_backend: String,
}

impl std::fmt::Debug for Engine {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Engine")
            .field("gpu", &self.shader_backend)
            .finish()
    }
}

impl Engine {
    /// Initialize the OpenCam v2 engine (Tokio runtime, QUIC identity, mDNS discovery, GPU probe).
    pub fn new() -> Result<Self> {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()?;
        let identity = Identity::generate("OpenCam")?;
        let discovery = Discovery::start();
        let probe = ShaderPipeline::new();
        let shader_backend = probe.backend_name().to_owned();

        let telemetry = Telemetry {
            mode: "idle".into(),
            gpu_backend: shader_backend.clone(),
            ..Default::default()
        };

        Ok(Self {
            rt,
            identity,
            discovery,
            look: Arc::new(RwLock::new(LookParams::default())),
            settings: Arc::new(RwLock::new(CameraSettings::default())),
            local_lenses: Arc::new(RwLock::new(Vec::new())),
            telemetry: Arc::new(Mutex::new(telemetry)),
            frame: Arc::new(Mutex::new(FrameBuffer::default())),
            frame_seq: Arc::new(AtomicU64::new(0)),
            notify: Arc::new(Mutex::new(None)),
            vcam: Arc::new(Mutex::new(None)),
            stop_flag: Arc::new(AtomicBool::new(false)),
            session_stop: Arc::new(Mutex::new(None)),
            control_tx: Arc::new(Mutex::new(None)),
            phone_video_tx: Arc::new(Mutex::new(None)),
            shader_backend,
        })
    }

    /// Register a native frame-available callback (used by Flutter's native external texture).
    pub fn set_frame_notifier(&self, func: Option<FrameNotifyFn>, ctx: *mut std::ffi::c_void) {
        let mut guard = self.notify.lock().expect("notify lock poisoned");
        *guard = func.map(|f| NotifyCallback { func: f, ctx });
    }

    /// Access the shared latest-frame mutex for zero-copy texture upload.
    #[must_use]
    pub fn frame_lock(&self) -> &Mutex<FrameBuffer> {
        &self.frame
    }

    /// Monotonically increasing frame counter.
    #[must_use]
    pub fn frame_seq(&self) -> u64 {
        self.frame_seq.load(Ordering::Acquire)
    }

    /// Update GPU look parameters immediately (and forward to remote phone if connected).
    pub fn set_look(&self, look: LookParams) {
        *self.look.write().expect("look lock poisoned") = look;
        if let Some(tx) = self.control_tx.lock().expect("ctrl lock poisoned").as_ref() {
            let _ = tx.send(ControlMessage::UpdateLook { look });
        }
    }

    /// Current look parameters.
    #[must_use]
    pub fn look(&self) -> LookParams {
        *self.look.read().expect("look lock poisoned")
    }

    /// Update local phone lens/sensor capabilities advertised to desktop over QUIC `Hello`.
    pub fn set_local_lenses(&self, lenses: Vec<LensInfo>) {
        *self.local_lenses.write().expect("lenses lock poisoned") = lenses.clone();
        self.telemetry.lock().expect("telemetry lock").lenses = lenses;
    }

    /// Update camera capture settings and push them over the QUIC control channel.
    pub fn set_settings(&self, settings: CameraSettings) {
        *self.settings.write().expect("settings lock poisoned") = settings.clone();
        if let Some(tx) = self.control_tx.lock().expect("ctrl lock poisoned").as_ref() {
            let _ = tx.send(ControlMessage::UpdateSettings { settings });
        }
    }

    /// Current camera settings.
    #[must_use]
    pub fn settings(&self) -> CameraSettings {
        self.settings
            .read()
            .expect("settings lock poisoned")
            .clone()
    }

    /// Snapshot live telemetry.
    #[must_use]
    pub fn telemetry(&self) -> Telemetry {
        self.telemetry
            .lock()
            .expect("telemetry lock poisoned")
            .clone()
    }

    /// Snapshot discovered peers on LAN/Tailscale.
    #[must_use]
    pub fn discovered_peers(&self) -> Vec<DiscoveredPeer> {
        self.discovery.snapshot()
    }

    /// Generate this device's `opencam2://` QR pairing link (includes both LAN and Tailscale IPs).
    #[must_use]
    pub fn pairing_uri(&self, device_name: &str, port: u16) -> String {
        let addrs = local_ipv4_addrs();
        let host = addrs
            .first()
            .map(|(ip, _)| ip.clone())
            .unwrap_or_else(|| "127.0.0.1".into());
        let alt_hosts = addrs.iter().skip(1).map(|(ip, _)| ip.clone()).collect();
        PairingLink {
            host,
            port: if port == 0 { DEFAULT_PORT } else { port },
            fingerprint: self.identity.fingerprint.clone(),
            token: self.identity.fingerprint[..12].to_owned(),
            name: device_name.to_owned(),
            alt_hosts,
        }
        .to_uri()
    }

    /// Snapshot OS environment info for noob-friendly onboarding (VCam readiness, USB phone, IPs).
    #[must_use]
    pub fn env_status_json(&self) -> String {
        let vcam = VirtualCamera::probe_status();
        let usb_phone = detect_adb_usb_device().unwrap_or_default();
        let addrs = local_ipv4_addrs();
        let has_tailscale = addrs.iter().any(|(_, kind)| *kind == "tailscale");
        let has_wifi = addrs.iter().any(|(_, kind)| *kind == "wifi");
        serde_json::json!({
            "vcam": vcam,
            "usbPhone": usb_phone,
            "hasWifi": has_wifi,
            "hasTailscale": has_tailscale,
        })
        .to_string()
    }

    /// Enable or disable direct Linux V4L2 virtual camera output.
    pub fn set_vcam_enabled(&self, enabled: bool, device: &str) -> Result<String> {
        let mut guard = self.vcam.lock().expect("vcam lock poisoned");
        if !enabled {
            *guard = None;
            let mut t = self.telemetry.lock().expect("telemetry lock poisoned");
            t.vcam_active = false;
            t.vcam_device.clear();
            return Ok(String::new());
        }
        let fb = self.frame.lock().expect("frame lock poisoned");
        let w = if fb.width >= 2 { fb.width } else { 1280 };
        let h = if fb.height >= 2 { fb.height } else { 720 };
        drop(fb);

        let vcam = VirtualCamera::start(device, w, h)?;
        let path = vcam.device().to_owned();
        *guard = Some(vcam);
        let mut t = self.telemetry.lock().expect("telemetry lock poisoned");
        t.vcam_active = true;
        t.vcam_device = path.clone();
        t.last_error.clear();
        Ok(path)
    }

    /// Stop any active session (client, host, or studio preview generator).
    pub fn disconnect(&self) {
        if let Some(session) = self.session_stop.lock().expect("session lock").take() {
            session.stop.store(true, Ordering::Release);
            session.cancel.notify_waiters();
        }
        *self.control_tx.lock().expect("ctrl lock") = None;
        *self.phone_video_tx.lock().expect("phone tx lock") = None;
        let mut t = self.telemetry.lock().expect("telemetry lock");
        t.connected = false;
        t.mode = "idle".into();
        t.fps = 0.0;
        t.bitrate_mbps = 0.0;
    }

    /// Connect as a desktop client to an `opencam2://` QR pairing URI.
    pub fn connect_uri(&self, uri: &str) -> Result<()> {
        let link = PairingLink::parse(uri)?;
        self.connect(&link.host, link.port, &link.fingerprint, &link.name)
    }

    /// Forward ADB USB port (`adb forward tcp:4938 tcp:4938`) and connect over USB TCP loopback.
    pub fn connect_usb(&self) -> Result<()> {
        let _ = setup_adb_usb(DEFAULT_PORT, DEFAULT_PORT)?;
        self.connect_tcp_usb(DEFAULT_PORT)
    }

    /// Connect over local ADB-forwarded TCP stream (ADB forwards TCP, not UDP).
    pub fn connect_tcp_usb(&self, port: u16) -> Result<()> {
        self.disconnect();
        let stop = Arc::new(AtomicBool::new(false));
        let cancel = Arc::new(Notify::new());
        *self.session_stop.lock().expect("session lock") = Some(SessionHandle {
            stop: Arc::clone(&stop),
            cancel: Arc::clone(&cancel),
        });

        let look = Arc::clone(&self.look);
        let telemetry = Arc::clone(&self.telemetry);
        let frame = Arc::clone(&self.frame);
        let frame_seq = Arc::clone(&self.frame_seq);
        let notify = Arc::clone(&self.notify);
        let vcam = Arc::clone(&self.vcam);
        let global_stop = Arc::clone(&self.stop_flag);

        {
            let mut t = telemetry.lock().expect("telemetry lock");
            t.mode = "usb-connecting".into();
            t.peer_name = "USB Phone".into();
            t.peer_addr = format!("127.0.0.1:{port}");
            t.last_error.clear();
        }

        self.rt.spawn(async move {
            let mut stream = match tokio::time::timeout(
                Duration::from_secs(3),
                TcpStream::connect(("127.0.0.1", port)),
            )
            .await
            {
                Ok(Ok(s)) => s,
                Ok(Err(err)) => {
                    if !stop.load(Ordering::Acquire) {
                        let mut t = telemetry.lock().expect("tele lock");
                        t.mode = "error".into();
                        t.last_error = format!("USB TCP connect failed: {err}");
                    }
                    return;
                }
                Err(_) => {
                    if !stop.load(Ordering::Acquire) {
                        let mut t = telemetry.lock().expect("tele lock");
                        t.mode = "error".into();
                        t.last_error = "USB connect timed out — start Phone host first".into();
                    }
                    return;
                }
            };
            let _ = stream.set_nodelay(true);
            {
                let mut t = telemetry.lock().expect("tele lock");
                t.connected = true;
                t.mode = "usb".into();
                t.rtt_ms = 0.8;
                t.last_error.clear();
            }

            let (raw_tx, mut raw_rx) = mpsc::channel::<(FrameHeader, Vec<u8>)>(2);
            let stop_dec = Arc::clone(&stop);
            let gstop_dec = Arc::clone(&global_stop);
            let tele_dec = Arc::clone(&telemetry);
            let _dec = tokio::task::spawn_blocking(move || {
                run_decode_worker(
                    &mut raw_rx,
                    &stop_dec,
                    &gstop_dec,
                    &look,
                    &tele_dec,
                    &frame,
                    &frame_seq,
                    &notify,
                    &vcam,
                );
            });

            let mut hdr_buf = [0u8; crate::proto::FRAME_HEADER_LEN];
            while !stop.load(Ordering::Acquire) && !global_stop.load(Ordering::Acquire) {
                let read_res = tokio::select! {
                    _ = cancel.notified() => break,
                    r = stream.read_exact(&mut hdr_buf) => r,
                };
                if read_res.is_err() {
                    break;
                }
                let Ok(hdr) = FrameHeader::from_bytes(&hdr_buf) else {
                    break;
                };
                let mut payload = vec![0u8; hdr.payload_len as usize];
                let body_res = tokio::select! {
                    _ = cancel.notified() => break,
                    r = stream.read_exact(&mut payload) => r,
                };
                if body_res.is_err() {
                    break;
                }
                if raw_tx.try_send((hdr, payload)).is_err() {
                    telemetry.lock().expect("tele lock").frames_dropped += 1;
                }
            }
            if !stop.load(Ordering::Acquire) {
                let mut t = telemetry.lock().expect("tele lock");
                t.connected = false;
                t.mode = "disconnected".into();
            }
        });
        Ok(())
    }

    /// Connect as a desktop QUIC client to `host:port` with optional pinned SHA-256 fingerprint.
    pub fn connect(&self, host: &str, port: u16, fingerprint: &str, peer_name: &str) -> Result<()> {
        self.disconnect();
        let addr = parse_addr(host, port)?;
        let stop = Arc::new(AtomicBool::new(false));
        let cancel = Arc::new(Notify::new());
        *self.session_stop.lock().expect("session lock") = Some(SessionHandle {
            stop: Arc::clone(&stop),
            cancel: Arc::clone(&cancel),
        });

        let (ctrl_tx, mut ctrl_rx) = mpsc::unbounded_channel::<ControlMessage>();
        *self.control_tx.lock().expect("ctrl lock") = Some(ctrl_tx);

        let look = Arc::clone(&self.look);
        let telemetry = Arc::clone(&self.telemetry);
        let frame = Arc::clone(&self.frame);
        let frame_seq = Arc::clone(&self.frame_seq);
        let notify = Arc::clone(&self.notify);
        let vcam = Arc::clone(&self.vcam);
        let fp = fingerprint.to_owned();
        let name = peer_name.to_owned();
        let global_stop = Arc::clone(&self.stop_flag);

        {
            let mut t = telemetry.lock().expect("telemetry lock");
            t.mode = "connecting".into();
            t.peer_name = name.clone();
            t.peer_addr = addr.to_string();
            t.last_error.clear();
        }

        self.rt.spawn(async move {
            let expected = (!fp.is_empty()).then_some(fp.as_str());
            let (_ep, conn) = match connect_client(addr, expected).await {
                Ok(pair) => pair,
                Err(err) => {
                    let mut t = telemetry.lock().expect("telemetry lock");
                    t.mode = "error".into();
                    t.connected = false;
                    t.last_error = format!("{err:#}");
                    return;
                }
            };

            {
                let mut t = telemetry.lock().expect("telemetry lock");
                t.connected = true;
                t.mode = "quic".into();
                t.last_error.clear();
            }

            // Spawn prioritized bidirectional control stream + RTT heartbeat.
            let conn_ctrl = conn.clone();
            let stop_ctrl = Arc::clone(&stop);
            let tele_ctrl = Arc::clone(&telemetry);
            tokio::spawn(async move {
                let Ok((mut send, mut recv)) = conn_ctrl.open_bi().await else {
                    return;
                };
                let mut ping_tick = tokio::time::interval(Duration::from_secs(1));
                loop {
                    if stop_ctrl.load(Ordering::Acquire) {
                        break;
                    }
                    tokio::select! {
                        Some(msg) = ctrl_rx.recv() => {
                            if write_control(&mut send, &msg).await.is_err() {
                                break;
                            }
                        }
                        _ = ping_tick.tick() => {
                            let now_us = now_micros();
                            let _ = write_control(&mut send, &ControlMessage::Ping { sent_us: now_us }).await;
                        }
                        incoming = read_control(&mut recv) => {
                            match incoming {
                                Ok(ControlMessage::Pong { sent_us }) => {
                                    let rtt_ms = now_micros().saturating_sub(sent_us) as f32 / 1000.0;
                                    tele_ctrl.lock().expect("telemetry lock").rtt_ms = rtt_ms;
                                }
                                Ok(ControlMessage::Hello {
                                    device_name,
                                    lenses,
                                    settings,
                                    ..
                                }) => {
                                    let mut t = tele_ctrl.lock().expect("telemetry lock");
                                    t.peer_name = device_name;
                                    if !lenses.is_empty() {
                                        t.lenses = lenses;
                                    }
                                    t.active_settings = Some(settings);
                                }
                                Ok(_) => {}
                                Err(_) => break,
                            }
                        }
                    }
                }
            });

            // Video receive + decode + GPU grade loop on blocking worker so async runtime never stalls.
            let (raw_tx, mut raw_rx) = mpsc::channel::<(FrameHeader, Vec<u8>)>(2);
            let stop_dec = Arc::clone(&stop);
            let gstop_dec = Arc::clone(&global_stop);
            let tele_dec = Arc::clone(&telemetry);
            let _dec_handle = tokio::task::spawn_blocking(move || {
                run_decode_worker(
                    &mut raw_rx,
                    &stop_dec,
                    &gstop_dec,
                    &look,
                    &tele_dec,
                    &frame,
                    &frame_seq,
                    &notify,
                    &vcam,
                );
            });

            while !stop.load(Ordering::Acquire) && !global_stop.load(Ordering::Acquire) {
                let next = tokio::select! {
                    _ = cancel.notified() => break,
                    res = recv_video_frame(&conn) => res,
                };
                match next {
                    Ok(item) => {
                        if raw_tx.try_send(item).is_err() {
                            telemetry.lock().expect("tele lock").frames_dropped += 1;
                        }
                    }
                    Err(err) => {
                        if !stop.load(Ordering::Acquire) {
                            let mut t = telemetry.lock().expect("tele lock");
                            t.connected = false;
                            t.mode = "disconnected".into();
                            t.last_error = format!("{err:#}");
                        }
                        break;
                    }
                }
            }
            conn.close(0u32.into(), b"disconnect");
        });

        Ok(())
    }

    /// Start hosting as a Desktop QUIC receiver so a phone can scan the PC's QR code and stream directly to it.
    pub fn start_receiver(&self, device_name: &str, port: u16) -> Result<u16> {
        self.disconnect();
        let _rt_guard = self.rt.enter();
        let (endpoint, addr) = bind_server(port, &self.identity)?;
        let bound_port = addr.port();

        let stop = Arc::new(AtomicBool::new(false));
        let cancel = Arc::new(Notify::new());
        *self.session_stop.lock().expect("session lock") = Some(SessionHandle {
            stop: Arc::clone(&stop),
            cancel: Arc::clone(&cancel),
        });

        let (ctrl_tx, mut ctrl_rx) = mpsc::unbounded_channel::<ControlMessage>();
        *self.control_tx.lock().expect("ctrl lock") = Some(ctrl_tx);

        let look = Arc::clone(&self.look);
        let telemetry = Arc::clone(&self.telemetry);
        let frame = Arc::clone(&self.frame);
        let frame_seq = Arc::clone(&self.frame_seq);
        let notify = Arc::clone(&self.notify);
        let vcam = Arc::clone(&self.vcam);
        let global_stop = Arc::clone(&self.stop_flag);
        let name = device_name.to_owned();

        {
            let mut t = telemetry.lock().expect("tele lock");
            t.connected = false;
            t.mode = "awaiting-scan".into();
            t.peer_name = name;
            t.peer_addr = format!("0.0.0.0:{bound_port}");
            t.last_error.clear();
        }

        self.rt.spawn(async move {
            while !stop.load(Ordering::Acquire) && !global_stop.load(Ordering::Acquire) {
                let incoming = tokio::select! {
                    _ = cancel.notified() => break,
                    inc = endpoint.accept() => match inc {
                        Some(i) => i,
                        None => break,
                    }
                };
                let Ok(conn) = incoming.await else {
                    continue;
                };
                {
                    let mut t = telemetry.lock().expect("tele lock");
                    t.connected = true;
                    t.mode = "quic".into();
                    t.peer_name = "Phone Camera".into();
                    t.peer_addr = conn.remote_address().to_string();
                    t.last_error.clear();
                }

                // Spawn control channel handler for this phone connection.
                let conn_ctrl = conn.clone();
                let stop_ctrl = Arc::clone(&stop);
                let tele_ctrl = Arc::clone(&telemetry);
                let (conn_ctrl_tx, mut conn_ctrl_rx) = mpsc::unbounded_channel::<ControlMessage>();
                let ctrl_fwd = tokio::spawn(async move {
                    if let Ok((mut send, mut recv)) = conn_ctrl.accept_bi().await {
                        let mut ping_tick = tokio::time::interval(Duration::from_secs(1));
                        loop {
                            if stop_ctrl.load(Ordering::Acquire) {
                                break;
                            }
                            tokio::select! {
                                Some(msg) = conn_ctrl_rx.recv() => {
                                    if write_control(&mut send, &msg).await.is_err() {
                                        break;
                                    }
                                }
                                _ = ping_tick.tick() => {
                                    let _ = write_control(&mut send, &ControlMessage::Ping { sent_us: now_micros() }).await;
                                }
                                incoming_msg = read_control(&mut recv) => {
                                    match incoming_msg {
                                        Ok(ControlMessage::Pong { sent_us }) => {
                                            let rtt_ms = now_micros().saturating_sub(sent_us) as f32 / 1000.0;
                                            tele_ctrl.lock().expect("tele lock").rtt_ms = rtt_ms;
                                        }
                                        Ok(ControlMessage::Hello {
                                            device_name,
                                            lenses,
                                            settings,
                                            ..
                                        }) => {
                                            let mut t = tele_ctrl.lock().expect("tele lock");
                                            t.peer_name = device_name;
                                            if !lenses.is_empty() {
                                                t.lenses = lenses;
                                            }
                                            t.active_settings = Some(settings);
                                        }
                                        Ok(_) => {}
                                        Err(_) => break,
                                    }
                                }
                            }
                        }
                    }
                });

                let (raw_tx, mut raw_rx) = mpsc::channel::<(FrameHeader, Vec<u8>)>(2);
                let stop_dec = Arc::clone(&stop);
                let gstop_dec = Arc::clone(&global_stop);
                let look_dec = Arc::clone(&look);
                let tele_dec = Arc::clone(&telemetry);
                let frame_dec = Arc::clone(&frame);
                let seq_dec = Arc::clone(&frame_seq);
                let notify_dec = Arc::clone(&notify);
                let vcam_dec = Arc::clone(&vcam);
                let dec_handle = tokio::task::spawn_blocking(move || {
                    run_decode_worker(
                        &mut raw_rx,
                        &stop_dec,
                        &gstop_dec,
                        &look_dec,
                        &tele_dec,
                        &frame_dec,
                        &seq_dec,
                        &notify_dec,
                        &vcam_dec,
                    );
                });

                while !stop.load(Ordering::Acquire) && !global_stop.load(Ordering::Acquire) {
                    tokio::select! {
                        _ = cancel.notified() => break,
                        Some(msg) = ctrl_rx.recv() => {
                            let _ = conn_ctrl_tx.send(msg);
                        }
                        res = recv_video_frame(&conn) => {
                            match res {
                                Ok(item) => {
                                    if raw_tx.try_send(item).is_err() {
                                        telemetry.lock().expect("tele lock").frames_dropped += 1;
                                    }
                                }
                                Err(_) => break,
                            }
                        }
                    }
                }
                drop(raw_tx);
                ctrl_fwd.abort();
                let _ = dec_handle.await;
                conn.close(0u32.into(), b"session ended");
                if !stop.load(Ordering::Acquire) {
                    let mut t = telemetry.lock().expect("tele lock");
                    t.connected = false;
                    t.mode = "awaiting-scan".into();
                    t.fps = 0.0;
                    t.bitrate_mbps = 0.0;
                }
            }
            endpoint.close(0u32.into(), b"receiver stopped");
        });

        Ok(bound_port)
    }

    /// Phone-side dialer: after scanning the PC's QR code, connect to Desktop's QUIC receiver
    /// (automatically trying LAN IP first, then Tailscale IP) and stream camera frames to it.
    pub fn stream_to_uri(&self, device_name: &str, uri: &str) -> Result<()> {
        let link = PairingLink::parse(uri)?;
        self.disconnect();

        let stop = Arc::new(AtomicBool::new(false));
        let cancel = Arc::new(Notify::new());
        *self.session_stop.lock().expect("session lock") = Some(SessionHandle {
            stop: Arc::clone(&stop),
            cancel: Arc::clone(&cancel),
        });
        let (video_tx, mut video_rx) = mpsc::channel::<(FrameHeader, Vec<u8>)>(2);
        *self.phone_video_tx.lock().expect("phone tx lock") = Some(video_tx);

        let telemetry = Arc::clone(&self.telemetry);
        let settings = Arc::clone(&self.settings);
        let local_lenses = Arc::clone(&self.local_lenses);
        let look = Arc::clone(&self.look);
        let name = device_name.to_owned();
        let global_stop = Arc::clone(&self.stop_flag);

        {
            let mut t = telemetry.lock().expect("tele lock");
            t.mode = "connecting".into();
            t.peer_name = link.name.clone();
            t.peer_addr = format!("{}:{}", link.host, link.port);
            t.last_error.clear();
        }

        self.rt.spawn(async move {
            let expected = (!link.fingerprint.is_empty()).then_some(link.fingerprint.as_str());
            let mut connected_pair = None;
            let mut last_err = String::new();
            for host in link.all_hosts() {
                if let Ok(addr) = parse_addr(host, link.port) {
                    match connect_client(addr, expected).await {
                        Ok(pair) => {
                            connected_pair = Some(pair);
                            break;
                        }
                        Err(e) => last_err = format!("{e:#}"),
                    }
                }
            }
            let Some((_ep, conn)) = connected_pair else {
                if !stop.load(Ordering::Acquire) {
                    let mut t = telemetry.lock().expect("tele lock");
                    t.mode = "error".into();
                    t.connected = false;
                    t.last_error = if last_err.is_empty() {
                        "Could not reach PC — check Wi-Fi or Tailscale".into()
                    } else {
                        last_err
                    };
                }
                return;
            };

            {
                let mut t = telemetry.lock().expect("tele lock");
                t.connected = true;
                t.mode = "quic-push".into();
                t.peer_addr = conn.remote_address().to_string();
                t.last_error.clear();
            }

            let conn_c = conn.clone();
            let settings_c = Arc::clone(&settings);
            let lenses_c = Arc::clone(&local_lenses);
            let tele_c = Arc::clone(&telemetry);
            let look_c = Arc::clone(&look);
            let name_c = name.clone();
            tokio::spawn(async move {
                if let Ok((mut send, mut recv)) = conn_c.open_bi().await {
                    let init_s = settings_c.read().expect("settings lock").clone();
                    let init_l = lenses_c.read().expect("lenses lock").clone();
                    let _ = write_control(
                        &mut send,
                        &ControlMessage::Hello {
                            device_name: name_c,
                            token: link.token,
                            lenses: init_l,
                            settings: init_s,
                        },
                    )
                    .await;
                    while let Ok(msg) = read_control(&mut recv).await {
                        match msg {
                            ControlMessage::Ping { sent_us } => {
                                let _ = write_control(&mut send, &ControlMessage::Pong { sent_us })
                                    .await;
                            }
                            ControlMessage::UpdateSettings { settings: next } => {
                                *settings_c.write().expect("settings lock") = next.clone();
                                tele_c.lock().expect("tele lock").active_settings = Some(next);
                            }
                            ControlMessage::UpdateLook { look: next } => {
                                *look_c.write().expect("look lock") = next;
                            }
                            _ => {}
                        }
                    }
                }
            });

            while !stop.load(Ordering::Acquire) && !global_stop.load(Ordering::Acquire) {
                let item = tokio::select! {
                    _ = cancel.notified() => break,
                    v = video_rx.recv() => match v {
                        Some(x) => x,
                        None => break,
                    }
                };
                if send_video_frame(&conn, &item.0, &item.1).await.is_err() {
                    break;
                }
            }
            conn.close(0u32.into(), b"stream stopped");
            if !stop.load(Ordering::Acquire) {
                let mut t = telemetry.lock().expect("tele lock");
                t.connected = false;
                t.mode = "disconnected".into();
            }
        });
        Ok(())
    }

    /// Start hosting as a QUIC (+ localhost USB TCP) phone camera server on `port`.
    pub fn start_host(&self, device_name: &str, port: u16) -> Result<u16> {
        self.disconnect();
        let _rt_guard = self.rt.enter();
        let (endpoint, addr) = bind_server(port, &self.identity)?;
        let bound_port = addr.port();
        let _ = self
            .discovery
            .advertise(device_name, bound_port, &self.identity.fingerprint);

        let stop = Arc::new(AtomicBool::new(false));
        let cancel = Arc::new(Notify::new());
        *self.session_stop.lock().expect("session lock") = Some(SessionHandle {
            stop: Arc::clone(&stop),
            cancel: Arc::clone(&cancel),
        });
        let (video_tx, mut video_rx) = mpsc::channel::<(FrameHeader, Vec<u8>)>(2);
        *self.phone_video_tx.lock().expect("phone tx lock") = Some(video_tx);

        let telemetry = Arc::clone(&self.telemetry);
        let name = device_name.to_owned();
        let settings = Arc::clone(&self.settings);
        let local_lenses = Arc::clone(&self.local_lenses);
        let look = Arc::clone(&self.look);
        let global_stop = Arc::clone(&self.stop_flag);

        {
            let mut t = telemetry.lock().expect("tele lock");
            t.mode = "hosting".into();
            t.peer_name = name.clone();
            t.peer_addr = format!("0.0.0.0:{bound_port}");
            t.last_error.clear();
        }

        // Also listen on localhost TCP for ADB USB forwarding (`adb forward tcp:4938 tcp:4938`).
        let usb_writer: Arc<tokio::sync::Mutex<Option<TcpStream>>> =
            Arc::new(tokio::sync::Mutex::new(None));
        let usb_writer_accept = Arc::clone(&usb_writer);
        let stop_usb = Arc::clone(&stop);
        let cancel_usb = Arc::clone(&cancel);
        let tele_usb = Arc::clone(&telemetry);
        self.rt.spawn(async move {
            let Ok(listener) = TcpListener::bind(("127.0.0.1", bound_port)).await else {
                return;
            };
            while !stop_usb.load(Ordering::Acquire) {
                let accepted = tokio::select! {
                    _ = cancel_usb.notified() => break,
                    r = listener.accept() => r,
                };
                if let Ok((sock, peer)) = accepted {
                    let _ = sock.set_nodelay(true);
                    *usb_writer_accept.lock().await = Some(sock);
                    let mut t = tele_usb.lock().expect("tele lock");
                    t.connected = true;
                    t.peer_addr = format!("usb:{peer}");
                }
            }
        });

        self.rt.spawn(async move {
            type CachedFrame = Arc<Mutex<Option<(FrameHeader, Vec<u8>)>>>;
            let active_conn: Arc<Mutex<Option<quinn::Connection>>> = Arc::new(Mutex::new(None));
            let codec_config: CachedFrame = Arc::new(Mutex::new(None));
            let conn_sender = Arc::clone(&active_conn);
            let cfg_sender = Arc::clone(&codec_config);
            let usb_sender = Arc::clone(&usb_writer);
            let stop_send = Arc::clone(&stop);
            let cancel_send = Arc::clone(&cancel);

            tokio::spawn(async move {
                loop {
                    let item = tokio::select! {
                        _ = cancel_send.notified() => break,
                        v = video_rx.recv() => match v {
                            Some(x) => x,
                            None => break,
                        }
                    };
                    if stop_send.load(Ordering::Acquire) {
                        break;
                    }
                    let (hdr, payload) = item;
                    if matches!(hdr.codec, Codec::H264 | Codec::Hevc | Codec::Av1)
                        && payload.len() <= 512
                        && (hdr.flags & flags::KEYFRAME) == 0
                    {
                        *cfg_sender.lock().expect("cfg lock") = Some((hdr, payload.clone()));
                    }
                    let conn = conn_sender.lock().expect("conn lock").clone();
                    if let Some(c) = conn {
                        let _ = send_video_frame(&c, &hdr, &payload).await;
                    }
                    let mut usb_guard = usb_sender.lock().await;
                    if let Some(sock) = usb_guard.as_mut() {
                        let ok = sock.write_all(&hdr.to_bytes()).await.is_ok()
                            && sock.write_all(&payload).await.is_ok();
                        if !ok {
                            *usb_guard = None;
                        }
                    }
                }
            });

            while !stop.load(Ordering::Acquire) && !global_stop.load(Ordering::Acquire) {
                let incoming = tokio::select! {
                    _ = cancel.notified() => break,
                    inc = endpoint.accept() => match inc {
                        Some(i) => i,
                        None => break,
                    }
                };
                let Ok(conn) = incoming.await else {
                    continue;
                };
                *active_conn.lock().expect("conn lock") = Some(conn.clone());
                {
                    let mut t = telemetry.lock().expect("tele lock");
                    t.connected = true;
                    t.peer_addr = conn.remote_address().to_string();
                }

                let cached_cfg = codec_config.lock().expect("cfg lock").clone();
                if let Some((cfg_hdr, cfg_data)) = cached_cfg {
                    let _ = send_video_frame(&conn, &cfg_hdr, &cfg_data).await;
                }

                let conn_c = conn.clone();
                let active_c = Arc::clone(&active_conn);
                let tele_c = Arc::clone(&telemetry);
                let settings_c = Arc::clone(&settings);
                let lenses_c = Arc::clone(&local_lenses);
                let look_c = Arc::clone(&look);
                let name_c = name.clone();
                tokio::spawn(async move {
                    if let Ok((mut send, mut recv)) = conn_c.accept_bi().await {
                        let initial_settings = settings_c.read().expect("settings lock").clone();
                        let init_lenses = lenses_c.read().expect("lenses lock").clone();
                        let _ = write_control(
                            &mut send,
                            &ControlMessage::Hello {
                                device_name: name_c,
                                token: String::new(),
                                lenses: init_lenses,
                                settings: initial_settings,
                            },
                        )
                        .await;
                        while let Ok(msg) = read_control(&mut recv).await {
                            match msg {
                                ControlMessage::Ping { sent_us } => {
                                    let _ =
                                        write_control(&mut send, &ControlMessage::Pong { sent_us })
                                            .await;
                                }
                                ControlMessage::UpdateSettings { settings: next } => {
                                    *settings_c.write().expect("settings lock") = next.clone();
                                    tele_c.lock().expect("tele lock").active_settings = Some(next);
                                }
                                ControlMessage::UpdateLook { look: next } => {
                                    *look_c.write().expect("look lock") = next;
                                }
                                _ => {}
                            }
                        }
                    }
                    let mut guard = active_c.lock().expect("conn lock");
                    if guard
                        .as_ref()
                        .is_some_and(|c| c.stable_id() == conn_c.stable_id())
                    {
                        *guard = None;
                        tele_c.lock().expect("tele lock").connected = false;
                    }
                });
            }
            endpoint.close(0u32.into(), b"host stopped");
        });

        Ok(bound_port)
    }

    /// Push an encoded camera frame (from Android MediaCodec / iOS VideoToolbox) into the QUIC host.
    pub fn push_host_frame(&self, frame: HostFrame) -> bool {
        let Some(tx) = self
            .phone_video_tx
            .lock()
            .expect("phone tx lock")
            .as_ref()
            .cloned()
        else {
            return false;
        };
        let seq = self.frame_seq.fetch_add(1, Ordering::AcqRel) as u32;
        let hdr = FrameHeader {
            codec: frame.codec,
            flags: if frame.keyframe { flags::KEYFRAME } else { 0 },
            rotation: frame.rotation,
            seq,
            pts_us: frame.pts_us,
            width: frame.width,
            height: frame.height,
            payload_len: frame.payload.len() as u32,
        };
        tx.try_send((hdr, frame.payload)).is_ok()
    }

    /// Start an animated 60fps synthetic studio feed running through the real WGSL GPU shader pipeline.
    /// Dynamically reflects live custom resolutions and full-sensor 4:3 open-gate mode.
    pub fn start_studio_preview(&self, width: u32, height: u32) {
        self.disconnect();
        let stop = Arc::new(AtomicBool::new(false));
        let cancel = Arc::new(Notify::new());
        *self.session_stop.lock().expect("session lock") = Some(SessionHandle {
            stop: Arc::clone(&stop),
            cancel,
        });

        let look = Arc::clone(&self.look);
        let settings = Arc::clone(&self.settings);
        let telemetry = Arc::clone(&self.telemetry);
        let frame = Arc::clone(&self.frame);
        let frame_seq = Arc::clone(&self.frame_seq);
        let notify = Arc::clone(&self.notify);
        let vcam = Arc::clone(&self.vcam);
        let global_stop = Arc::clone(&self.stop_flag);

        {
            let mut s = settings.write().expect("settings lock");
            s.width = width;
            s.height = height;
        }

        let demo_lenses = vec![
            LensInfo {
                id: "0".into(),
                label: "Wide 24mm".into(),
                facing: "back".into(),
                focal_mm: 24.0,
                max_zoom: 8.0,
                sensor_width: 4032,
                sensor_height: 3024,
                max_fps: 60,
                supported_sizes: vec![
                    [4032, 3024],
                    [3840, 2160],
                    [2560, 1440],
                    [1920, 1440],
                    [1920, 1080],
                    [1280, 720],
                ],
            },
            LensInfo {
                id: "2".into(),
                label: "Ultra-Wide 13mm".into(),
                facing: "back".into(),
                focal_mm: 13.0,
                max_zoom: 4.0,
                sensor_width: 4000,
                sensor_height: 3000,
                max_fps: 60,
                supported_sizes: vec![[4000, 3000], [3840, 2160], [1920, 1080], [1280, 720]],
            },
            LensInfo {
                id: "3".into(),
                label: "Telephoto 77mm".into(),
                facing: "back".into(),
                focal_mm: 77.0,
                max_zoom: 12.0,
                sensor_width: 4000,
                sensor_height: 3000,
                max_fps: 60,
                supported_sizes: vec![[4000, 3000], [3840, 2160], [1920, 1080], [1280, 720]],
            },
            LensInfo {
                id: "1".into(),
                label: "Front 22mm".into(),
                facing: "front".into(),
                focal_mm: 22.0,
                max_zoom: 4.0,
                sensor_width: 3264,
                sensor_height: 2448,
                max_fps: 60,
                supported_sizes: vec![[3264, 2448], [1920, 1440], [1920, 1080], [1280, 720]],
            },
        ];

        {
            let mut t = telemetry.lock().expect("tele lock");
            t.connected = true;
            t.mode = "studio-demo".into();
            t.peer_name = "Studio Test Sensor".into();
            t.peer_addr = "local GPU".into();
            t.width = width;
            t.height = height;
            t.rtt_ms = 0.2;
            t.lenses = demo_lenses;
            t.last_error.clear();
        }

        let _ = thread::Builder::new()
            .name("opencam-demo".into())
            .spawn(move || {
                let mut pipeline = ShaderPipeline::new();
                let mut cur_w = width;
                let mut cur_h = height;
                let mut raw = vec![0u8; (cur_w * cur_h * 4) as usize];
                let mut graded = Vec::new();
                let start = Instant::now();
                let mut win_start = Instant::now();
                let mut win_frames = 0u32;

                while !stop.load(Ordering::Acquire) && !global_stop.load(Ordering::Acquire) {
                    let tick_start = Instant::now();
                    let cur_settings = settings.read().expect("settings lock").clone();
                    // Demo caps synthetic CPU chart rendering to 1920px longest side while
                    // preserving exact requested aspect ratio (including 4:3 full-sensor open gate).
                    let (req_w, req_h) = if cur_settings.full_sensor {
                        (1440u32, 1080u32)
                    } else {
                        let rw = cur_settings.width.clamp(160, 3840) & !1;
                        let rh = cur_settings.height.clamp(90, 2160) & !1;
                        if rw > 1920 || rh > 1920 {
                            let scale = 1920.0 / (rw.max(rh) as f32);
                            (
                                ((rw as f32 * scale) as u32).clamp(160, 1920) & !1,
                                ((rh as f32 * scale) as u32).clamp(90, 1920) & !1,
                            )
                        } else {
                            (rw, rh)
                        }
                    };
                    if req_w != cur_w || req_h != cur_h {
                        cur_w = req_w;
                        cur_h = req_h;
                        raw.resize((cur_w * cur_h * 4) as usize, 0);
                    }

                    let t = start.elapsed().as_secs_f32();
                    render_studio_chart(&mut raw, cur_w, cur_h, t);

                    let current_look = *look.read().expect("look lock");
                    if let Ok((ow, oh)) =
                        pipeline.process_into(&raw, cur_w, cur_h, &current_look, &mut graded)
                    {
                        publish_frame(&frame, &frame_seq, &notify, &vcam, &graded, ow, oh);
                        win_frames += 1;
                        let dt = win_start.elapsed().as_secs_f32();
                        if dt >= 0.5 || cur_w != width || cur_h != height {
                            let mut tele = telemetry.lock().expect("tele lock");
                            tele.width = ow;
                            tele.height = oh;
                            if dt >= 0.5 {
                                tele.fps = win_frames as f32 / dt;
                                tele.frames_received += u64::from(win_frames);
                                win_start = Instant::now();
                                win_frames = 0;
                            }
                        }
                    }

                    let target_us = 1_000_000 / u64::from(cur_settings.fps.clamp(15, 60));
                    let elapsed = tick_start.elapsed();
                    if let Some(rem) = Duration::from_micros(target_us).checked_sub(elapsed) {
                        thread::sleep(rem);
                    }
                }
            });
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        self.stop_flag.store(true, Ordering::Release);
        self.disconnect();
        *self.vcam.lock().expect("vcam lock") = None;
    }
}

#[allow(clippy::too_many_arguments)]
fn run_decode_worker(
    raw_rx: &mut mpsc::Receiver<(FrameHeader, Vec<u8>)>,
    stop: &AtomicBool,
    global_stop: &AtomicBool,
    look: &RwLock<LookParams>,
    telemetry: &Mutex<Telemetry>,
    frame: &Mutex<FrameBuffer>,
    frame_seq: &AtomicU64,
    notify: &Mutex<Option<NotifyCallback>>,
    vcam: &Mutex<Option<VirtualCamera>>,
) {
    let mut decoder: Option<VideoDecoder> = None;
    let mut pipeline = ShaderPipeline::new();
    let mut decoded_rgba = Vec::new();
    let mut graded_rgba = Vec::new();
    let mut win_start = Instant::now();
    let mut win_frames = 0u32;
    let mut win_bytes = 0u64;

    while let Some((hdr, payload)) = raw_rx.blocking_recv() {
        if stop.load(Ordering::Acquire) || global_stop.load(Ordering::Acquire) {
            break;
        }
        win_bytes += payload.len() as u64;
        if decoder.as_ref().is_none_or(|d| d.codec() != hdr.codec) {
            match VideoDecoder::new(hdr.codec) {
                Ok(d) => decoder = Some(d),
                Err(err) => {
                    telemetry.lock().expect("tele lock").last_error = format!("{err:#}");
                    continue;
                }
            }
        }
        let Some(dec) = decoder.as_mut() else {
            continue;
        };
        let Ok(Some((w, h))) = dec.decode_into(
            &payload,
            u32::from(hdr.width),
            u32::from(hdr.height),
            &mut decoded_rgba,
        ) else {
            continue;
        };

        let mut current_look = *look.read().expect("look lock");
        current_look.rotation =
            ((current_look.rotation as i32 + i32::from(hdr.rotation)) & 3) as f32;
        if (hdr.flags & flags::MIRRORED) != 0 {
            current_look.mirror = if current_look.mirror > 0.5 { 0.0 } else { 1.0 };
        }

        let Ok((out_w, out_h)) =
            pipeline.process_into(&decoded_rgba, w, h, &current_look, &mut graded_rgba)
        else {
            continue;
        };

        publish_frame(frame, frame_seq, notify, vcam, &graded_rgba, out_w, out_h);

        win_frames += 1;
        let dt = win_start.elapsed().as_secs_f32();
        if dt >= 0.5 {
            let mut t = telemetry.lock().expect("tele lock");
            t.width = out_w;
            t.height = out_h;
            t.fps = win_frames as f32 / dt;
            t.bitrate_mbps = (win_bytes as f32 * 8.0) / (dt * 1_000_000.0);
            t.frames_received += u64::from(win_frames);
            win_start = Instant::now();
            win_frames = 0;
            win_bytes = 0;
        }
    }
}

fn publish_frame(
    frame: &Mutex<FrameBuffer>,
    frame_seq: &AtomicU64,
    notify: &Mutex<Option<NotifyCallback>>,
    vcam: &Mutex<Option<VirtualCamera>>,
    rgba: &[u8],
    width: u32,
    height: u32,
) {
    let seq = frame_seq.fetch_add(1, Ordering::AcqRel) + 1;
    {
        let mut fb = frame.lock().expect("frame lock poisoned");
        fb.width = width;
        fb.height = height;
        fb.seq = seq;
        fb.rgba.clear();
        fb.rgba.extend_from_slice(rgba);
    }
    if let Some(sink) = vcam.lock().expect("vcam lock poisoned").as_ref() {
        sink.offer(rgba, width, height);
    }
    let guard = notify.lock().expect("notify lock poisoned");
    if let Some(cb) = *guard {
        (cb.func)(cb.ctx);
    }
}

fn now_micros() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_micros() as u64)
        .unwrap_or(0)
}

/// Generates a rich studio calibration scene (soft color gradients, skin-tone patches, crisp
/// focus targets, specular highlight orb) so every shader slider & scope is immediately visible.
fn render_studio_chart(buf: &mut [u8], width: u32, height: u32, t: f32) {
    let w = width as f32;
    let h = height as f32;
    let cx = 0.5 + 0.16 * (t * 0.7).sin();
    let cy = 0.46 + 0.08 * (t * 1.1).cos();

    for y in 0..height {
        let ny = y as f32 / h;
        let row_off = (y * width) as usize * 4;
        for x in 0..width {
            let nx = x as f32 / w;

            // Deep studio backdrop gradient with subtle warm key / cool rim light.
            let mut r =
                0.07 + 0.24 * (1.0 - ny) + 0.14 * (nx * std::f32::consts::PI).sin().max(0.0);
            let mut g = 0.08 + 0.19 * (1.0 - ny) + 0.09 * ((nx + 0.3) * 2.5).sin().max(0.0);
            let mut b = 0.13 + 0.26 * ny + 0.18 * (1.0 - nx);

            // Soft moving studio key-light sphere (tests exposure, warmth, zebra, vignette).
            let dx = (nx - cx) * (w / h);
            let dy = ny - cy;
            let dist = (dx * dx + dy * dy).sqrt();
            if dist < 0.23 {
                let z = (1.0 - (dist / 0.23).powi(2)).sqrt();
                let rim = (1.0 - z).powf(2.0);
                r = 0.78 * z + 0.30 * rim;
                g = 0.58 * z + 0.52 * rim;
                b = 0.46 * z + 0.85 * rim;
                // Specular highlight for zebra testing.
                let sdx = dx + 0.06;
                let sdy = dy + 0.06;
                if sdx * sdx + sdy * sdy < 0.0022 {
                    r = 0.99;
                    g = 0.97;
                    b = 0.94;
                }
            }

            // Crisp Macbeth-inspired color checker bar along bottom for grading & peaking checks.
            if ny > 0.82 && ny < 0.92 && nx > 0.14 && nx < 0.86 {
                let idx = (((nx - 0.14) / 0.72) * 6.0) as usize;
                let patches: [(f32, f32, f32); 6] = [
                    (0.76, 0.56, 0.46), // skin
                    (0.32, 0.54, 0.78), // sky
                    (0.36, 0.64, 0.36), // foliage
                    (0.84, 0.28, 0.28), // red
                    (0.92, 0.78, 0.24), // yellow
                    (0.94, 0.94, 0.94), // white
                ];
                let (pr, pg, pb) = patches[idx.min(5)];
                r = pr;
                g = pg;
                b = pb;
            }

            let i = row_off + (x as usize) * 4;
            buf[i] = (r.clamp(0.0, 1.0) * 255.0) as u8;
            buf[i + 1] = (g.clamp(0.0, 1.0) * 255.0) as u8;
            buf[i + 2] = (b.clamp(0.0, 1.0) * 255.0) as u8;
            buf[i + 3] = 255;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn engine_demo_stream_produces_graded_frames() {
        let engine = Engine::new().expect("engine init");
        engine.start_studio_preview(320, 180);
        for _ in 0..50 {
            if engine.frame_seq() > 0 {
                break;
            }
            thread::sleep(Duration::from_millis(10));
        }
        assert!(engine.frame_seq() > 0, "demo stream should publish frames");
        let fb = engine.frame_lock().lock().expect("frame lock");
        assert_eq!((fb.width, fb.height), (320, 180));
        assert_eq!(fb.rgba.len(), 320 * 180 * 4);
        drop(fb);

        // Verify live custom resolution & full-sensor 4:3 open-gate switching.
        let mut s = engine.settings();
        s.full_sensor = true;
        engine.set_settings(s);
        for _ in 0..80 {
            let fb = engine.frame_lock().lock().expect("frame lock");
            if (fb.width, fb.height) == (1440, 1080) {
                break;
            }
            drop(fb);
            thread::sleep(Duration::from_millis(15));
        }
        let fb = engine.frame_lock().lock().expect("frame lock");
        assert_eq!((fb.width, fb.height), (1440, 1080));
        drop(fb);
        engine.disconnect();
    }

    #[test]
    fn engine_quic_host_to_client_end_to_end() {
        let phone = Engine::new().expect("phone engine");
        let port = phone.start_host("TestPhone", 0).expect("host");
        let uri = phone.pairing_uri("TestPhone", port);
        // Replace detected LAN IP with loopback for deterministic CI testing.
        let mut link = PairingLink::parse(&uri).expect("parse");
        link.host = "127.0.0.1".into();

        let desktop = Engine::new().expect("desktop engine");
        desktop.connect_uri(&link.to_uri()).expect("connect");

        // Wait for QUIC handshake.
        for _ in 0..80 {
            if desktop.telemetry().connected {
                break;
            }
            thread::sleep(Duration::from_millis(15));
        }
        assert!(
            desktop.telemetry().connected,
            "desktop should connect over QUIC"
        );

        // Push raw RGBA frame from phone -> desktop over QUIC.
        let payload = [120u8, 180, 220, 255].repeat(64 * 36);
        assert!(phone.push_host_frame(HostFrame {
            codec: Codec::Rgba,
            width: 64,
            height: 36,
            rotation: 0,
            keyframe: true,
            pts_us: 1_000,
            payload,
        }));

        for _ in 0..80 {
            if desktop.frame_seq() > 0 {
                break;
            }
            thread::sleep(Duration::from_millis(15));
        }
        assert!(desktop.frame_seq() > 0, "desktop should receive QUIC frame");
        let fb = desktop.frame_lock().lock().expect("frame lock");
        assert_eq!((fb.width, fb.height), (64, 36));
        assert_eq!(&fb.rgba[0..4], &[120, 180, 220, 255]);
    }

    #[test]
    fn engine_usb_tcp_host_to_client_end_to_end() {
        let phone = Engine::new().expect("phone engine");
        let port = phone.start_host("UsbPhone", 0).expect("host");
        // Give the localhost TCP listener a moment to bind.
        thread::sleep(Duration::from_millis(30));

        let desktop = Engine::new().expect("desktop engine");
        desktop.connect_tcp_usb(port).expect("usb connect");

        for _ in 0..80 {
            if desktop.telemetry().connected {
                break;
            }
            thread::sleep(Duration::from_millis(15));
        }
        assert!(
            desktop.telemetry().connected,
            "desktop should connect over USB TCP"
        );

        let payload = [40u8, 210, 160, 255].repeat(32 * 18);
        assert!(phone.push_host_frame(HostFrame {
            codec: Codec::Rgba,
            width: 32,
            height: 18,
            rotation: 0,
            keyframe: true,
            pts_us: 2_000,
            payload,
        }));

        for _ in 0..80 {
            if desktop.frame_seq() > 0 {
                break;
            }
            thread::sleep(Duration::from_millis(15));
        }
        assert!(
            desktop.frame_seq() > 0,
            "desktop should receive USB TCP frame"
        );
        let fb = desktop.frame_lock().lock().expect("frame lock");
        assert_eq!(&fb.rgba[0..4], &[40, 210, 160, 255]);
    }

    #[test]
    fn engine_host_releases_port_on_disconnect() {
        let phone = Engine::new().expect("phone engine");
        let port = phone.start_host("PhoneA", 0).expect("first bind");
        phone.disconnect();
        thread::sleep(Duration::from_millis(50));
        let rebound = phone.start_host("PhoneB", port).expect("rebind same port");
        assert_eq!(rebound, port);
        phone.disconnect();
    }

    #[test]
    fn engine_desktop_qr_receiver_accepts_phone_stream() {
        let desktop = Engine::new().expect("desktop engine");
        let port = desktop.start_receiver("MyPC", 0).expect("receiver");
        let uri = desktop.pairing_uri("MyPC", port);
        let mut link = PairingLink::parse(&uri).expect("parse qr uri");
        link.host = "127.0.0.1".into();
        link.alt_hosts.clear();

        let phone = Engine::new().expect("phone engine");
        phone
            .stream_to_uri("NothingPhone", &link.to_uri())
            .expect("stream to qr");

        for _ in 0..80 {
            if desktop.telemetry().connected {
                break;
            }
            thread::sleep(Duration::from_millis(15));
        }
        assert!(
            desktop.telemetry().connected,
            "desktop receiver should accept phone"
        );

        let payload = [230u8, 120, 60, 255].repeat(32 * 18);
        assert!(phone.push_host_frame(HostFrame {
            codec: Codec::Rgba,
            width: 32,
            height: 18,
            rotation: 0,
            keyframe: true,
            pts_us: 3_000,
            payload,
        }));

        for _ in 0..80 {
            if desktop.frame_seq() > 0 {
                break;
            }
            thread::sleep(Duration::from_millis(15));
        }
        assert!(
            desktop.frame_seq() > 0,
            "desktop receiver should display phone frame"
        );
        let fb = desktop.frame_lock().lock().expect("frame lock");
        assert_eq!(&fb.rgba[0..4], &[230, 120, 60, 255]);
    }
}
