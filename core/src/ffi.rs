//! Lean C-ABI FFI surface for `dart:ffi` and native Flutter external textures.
//!
//! Zero codegen, zero bridge bloat, `catch_unwind` at every boundary, and explicit memory ownership.

use std::ffi::{CStr, CString, c_char, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;

use crate::engine::{Engine, FrameNotifyFn, HostFrame};
use crate::proto::{Codec, LookParams};

/// Opaque engine handle owned by Flutter/host until [`opencam_destroy`].
pub type EngineHandle = *mut Engine;

/// Snapshot of the latest RGBA frame buffer copied into caller-provided out-pointers.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct FrameView {
    pub data: *const u8,
    pub len: usize,
    pub width: u32,
    pub height: u32,
    pub seq: u64,
}

fn cstr_to_str<'a>(ptr: *const c_char) -> &'a str {
    if ptr.is_null() {
        return "";
    }
    // SAFETY: Caller guarantees non-null pointers reference valid NUL-terminated UTF-8 strings.
    unsafe { CStr::from_ptr(ptr) }.to_str().unwrap_or("")
}

fn to_c_string(s: String) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("").expect("empty CString"))
        .into_raw()
}

/// Free a string returned by any `opencam_*` function.
///
/// # Safety
/// `ptr` must be null or a pointer previously returned by this library and not yet freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_string_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        // SAFETY: `ptr` originated from `CString::into_raw` in this crate.
        let _ = unsafe { CString::from_raw(ptr) };
    }
}

/// Create a new [`Engine`] instance. Returns null on initialization failure.
#[unsafe(no_mangle)]
pub extern "C" fn opencam_create() -> EngineHandle {
    catch_unwind(|| match Engine::new() {
        Ok(engine) => Box::into_raw(Box::new(engine)),
        Err(_) => ptr::null_mut(),
    })
    .unwrap_or(ptr::null_mut())
}

/// Destroy an [`Engine`] previously created by [`opencam_create`].
///
/// # Safety
/// `handle` must be null or a valid, live handle returned by [`opencam_create`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_destroy(handle: EngineHandle) {
    if !handle.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| {
            // SAFETY: Caller transfers exclusive ownership of the handle for destruction.
            let _ = unsafe { Box::from_raw(handle) };
        }));
    }
}

/// Register a thread-safe native frame-ready callback (e.g. Flutter's texture registrar notifier).
///
/// # Safety
/// `handle` must be valid, and `func` + `ctx` must remain valid until unregistered or destroyed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_set_frame_notifier(
    handle: EngineHandle,
    func: Option<FrameNotifyFn>,
    ctx: *mut c_void,
) {
    if handle.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        engine.set_frame_notifier(func, ctx);
    }));
}

/// Copy the latest frame metadata and pixels into `out_buf` (or query required size when `out_buf` is null).
/// Returns the byte count written (or needed), or `0` if no frame is available yet.
///
/// # Safety
/// `handle` must be valid; if `out_buf` is non-null it must point to at least `out_cap` writable bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_copy_latest_frame(
    handle: EngineHandle,
    out_buf: *mut u8,
    out_cap: usize,
    out_width: *mut u32,
    out_height: *mut u32,
    out_seq: *mut u64,
) -> usize {
    if handle.is_null() {
        return 0;
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        let fb = engine.frame_lock().lock().expect("frame lock");
        if fb.rgba.is_empty() {
            return 0;
        }
        if !out_buf.is_null() {
            if out_cap < fb.rgba.len() {
                return 0;
            }
            // SAFETY: Caller guarantees `out_buf` has capacity >= `out_cap >= fb.rgba.len()`.
            unsafe { ptr::copy_nonoverlapping(fb.rgba.as_ptr(), out_buf, fb.rgba.len()) };
        }
        if !out_width.is_null() {
            // SAFETY: Caller provided writable out-pointer.
            unsafe { *out_width = fb.width };
        }
        if !out_height.is_null() {
            // SAFETY: Caller provided writable out-pointer.
            unsafe { *out_height = fb.height };
        }
        if !out_seq.is_null() {
            // SAFETY: Caller provided writable out-pointer.
            unsafe { *out_seq = fb.seq };
        }
        fb.rgba.len()
    }))
    .unwrap_or(0)
}

/// Apply new [`LookParams`] immediately.
///
/// # Safety
/// `handle` and `look` must be valid non-null pointers.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_set_look(handle: EngineHandle, look: *const LookParams) {
    if handle.is_null() || look.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Both pointers validated non-null and `LookParams` is `#[repr(C)] Copy`.
        let engine = unsafe { &*handle };
        let params = unsafe { *look };
        engine.set_look(params);
    }));
}

/// Register local phone lens & native sensor capabilities (JSON array of `LensInfo`).
///
/// # Safety
/// `handle` must be valid and `json_ptr` must be a valid NUL-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_set_lenses_json(
    handle: EngineHandle,
    json_ptr: *const c_char,
) -> i32 {
    if handle.is_null() {
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        let json = cstr_to_str(json_ptr);
        match serde_json::from_str(json) {
            Ok(lenses) => {
                engine.set_local_lenses(lenses);
                0
            }
            Err(_) => -1,
        }
    }))
    .unwrap_or(-1)
}

/// Update camera settings from a JSON string. Returns `0` on success, `-1` on error.
///
/// # Safety
/// `handle` must be valid and `json_ptr` must be a valid NUL-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_set_settings_json(
    handle: EngineHandle,
    json_ptr: *const c_char,
) -> i32 {
    if handle.is_null() {
        return -1;
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        let json = cstr_to_str(json_ptr);
        match serde_json::from_str(json) {
            Ok(settings) => {
                engine.set_settings(settings);
                0
            }
            Err(_) => -1,
        }
    }))
    .unwrap_or(-1)
}

/// Return current telemetry as an owned JSON C string (free with [`opencam_string_free`]).
///
/// # Safety
/// `handle` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_telemetry_json(handle: EngineHandle) -> *mut c_char {
    if handle.is_null() {
        return ptr::null_mut();
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        let json = serde_json::to_string(&engine.telemetry()).unwrap_or_else(|_| "{}".into());
        to_c_string(json)
    }))
    .unwrap_or(ptr::null_mut())
}

/// Return currently discovered peers as a JSON array C string (free with [`opencam_string_free`]).
///
/// # Safety
/// `handle` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_peers_json(handle: EngineHandle) -> *mut c_char {
    if handle.is_null() {
        return ptr::null_mut();
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        let json =
            serde_json::to_string(&engine.discovered_peers()).unwrap_or_else(|_| "[]".into());
        to_c_string(json)
    }))
    .unwrap_or(ptr::null_mut())
}

/// Return this device's `opencam2://` QR pairing URI (free with [`opencam_string_free`]).
///
/// # Safety
/// `handle` must be valid and `name` must be null or a valid UTF-8 C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_pairing_uri(
    handle: EngineHandle,
    name: *const c_char,
    port: u16,
) -> *mut c_char {
    if handle.is_null() {
        return ptr::null_mut();
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        let label = match cstr_to_str(name) {
            "" => "OpenCam",
            s => s,
        };
        to_c_string(engine.pairing_uri(label, port))
    }))
    .unwrap_or(ptr::null_mut())
}

/// Connect to an `opencam2://` pairing URI. Returns empty string on success or error message.
///
/// # Safety
/// `handle` must be valid and `uri` must be a valid UTF-8 C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_connect_uri(
    handle: EngineHandle,
    uri: *const c_char,
) -> *mut c_char {
    if handle.is_null() {
        return to_c_string("null handle".into());
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        match engine.connect_uri(cstr_to_str(uri)) {
            Ok(()) => to_c_string(String::new()),
            Err(err) => to_c_string(format!("{err:#}")),
        }
    }))
    .unwrap_or_else(|_| to_c_string("panic in connect_uri".into()))
}

/// Connect directly to a host/port/fingerprint. Returns empty string on success or error message.
///
/// # Safety
/// `handle` must be valid and string pointers must be null or valid UTF-8 C strings.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_connect(
    handle: EngineHandle,
    host: *const c_char,
    port: u16,
    fingerprint: *const c_char,
    peer_name: *const c_char,
) -> *mut c_char {
    if handle.is_null() {
        return to_c_string("null handle".into());
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        match engine.connect(
            cstr_to_str(host),
            port,
            cstr_to_str(fingerprint),
            cstr_to_str(peer_name),
        ) {
            Ok(()) => to_c_string(String::new()),
            Err(err) => to_c_string(format!("{err:#}")),
        }
    }))
    .unwrap_or_else(|_| to_c_string("panic in connect".into()))
}

/// Set up ADB USB forward and connect to a USB phone. Returns empty string on success or error.
///
/// # Safety
/// `handle` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_connect_usb(handle: EngineHandle) -> *mut c_char {
    if handle.is_null() {
        return to_c_string("null handle".into());
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        match engine.connect_usb() {
            Ok(()) => to_c_string(String::new()),
            Err(err) => to_c_string(format!("{err:#}")),
        }
    }))
    .unwrap_or_else(|_| to_c_string("panic in connect_usb".into()))
}

/// Start QUIC desktop receiver so phones can scan the PC QR code and push video directly.
/// Returns bound port (> 0) on success or `0` on failure.
///
/// # Safety
/// `handle` must be valid and `name` must be null or a valid UTF-8 C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_start_receiver(
    handle: EngineHandle,
    name: *const c_char,
    port: u16,
) -> u16 {
    if handle.is_null() {
        return 0;
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        let label = match cstr_to_str(name) {
            "" => "OpenCam PC",
            s => s,
        };
        engine.start_receiver(label, port).unwrap_or(0)
    }))
    .unwrap_or(0)
}

/// Phone-side dialer: stream camera frames to a Desktop QR URI. Returns empty string on success.
///
/// # Safety
/// `handle` must be valid and `name`/`uri` must be valid UTF-8 C strings.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_stream_to_uri(
    handle: EngineHandle,
    name: *const c_char,
    uri: *const c_char,
) -> *mut c_char {
    if handle.is_null() {
        return to_c_string("null handle".into());
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        let label = match cstr_to_str(name) {
            "" => "OpenCam Phone",
            s => s,
        };
        match engine.stream_to_uri(label, cstr_to_str(uri)) {
            Ok(()) => to_c_string(String::new()),
            Err(err) => to_c_string(format!("{err:#}")),
        }
    }))
    .unwrap_or_else(|_| to_c_string("panic in stream_to_uri".into()))
}

/// Return OS environment status (VCam readiness, detected USB phone, Wi-Fi/Tailscale) as JSON.
///
/// # Safety
/// `handle` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_env_json(handle: EngineHandle) -> *mut c_char {
    if handle.is_null() {
        return ptr::null_mut();
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        to_c_string(engine.env_status_json())
    }))
    .unwrap_or(ptr::null_mut())
}

/// Start QUIC phone host server. Returns bound port (> 0) on success or `0` on failure.
///
/// # Safety
/// `handle` must be valid and `name` must be null or a valid UTF-8 C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_start_host(
    handle: EngineHandle,
    name: *const c_char,
    port: u16,
) -> u16 {
    if handle.is_null() {
        return 0;
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        let label = match cstr_to_str(name) {
            "" => "OpenCam Phone",
            s => s,
        };
        engine.start_host(label, port).unwrap_or(0)
    }))
    .unwrap_or(0)
}

/// Push an encoded camera frame into the running QUIC phone host.
///
/// # Safety
/// `handle` must be valid and `payload` must point to `payload_len` readable bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_push_host_frame(
    handle: EngineHandle,
    codec_id: u8,
    width: u16,
    height: u16,
    rotation: u8,
    keyframe: u8,
    pts_us: u64,
    payload: *const u8,
    payload_len: usize,
) -> i32 {
    if handle.is_null() || payload.is_null() || payload_len == 0 {
        return 0;
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle and `payload` of length `payload_len`.
        let engine = unsafe { &*handle };
        let Ok(codec) = Codec::from_wire(codec_id) else {
            return 0;
        };
        let bytes = unsafe { std::slice::from_raw_parts(payload, payload_len) }.to_vec();
        i32::from(engine.push_host_frame(HostFrame {
            codec,
            width,
            height,
            rotation,
            keyframe: keyframe != 0,
            pts_us,
            payload: bytes,
        }))
    }))
    .unwrap_or(0)
}

/// Start the local 60fps WGSL studio demo camera feed.
///
/// # Safety
/// `handle` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_start_demo(handle: EngineHandle, width: u32, height: u32) {
    if handle.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        engine.start_studio_preview(width.clamp(160, 3840) & !1, height.clamp(90, 2160) & !1);
    }));
}

/// Disconnect any active client, host, or demo stream.
///
/// # Safety
/// `handle` must be valid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_disconnect(handle: EngineHandle) {
    if handle.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        engine.disconnect();
    }));
}

/// Toggle direct V4L2 virtual camera output. Returns empty string on success, or error message.
///
/// # Safety
/// `handle` must be valid and `device` must be null or a valid UTF-8 C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn opencam_set_vcam(
    handle: EngineHandle,
    enabled: u8,
    device: *const c_char,
) -> *mut c_char {
    if handle.is_null() {
        return to_c_string("null handle".into());
    }
    catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Validated non-null `Engine` handle.
        let engine = unsafe { &*handle };
        match engine.set_vcam_enabled(enabled != 0, cstr_to_str(device)) {
            Ok(_) => to_c_string(String::new()),
            Err(err) => to_c_string(format!("{err:#}")),
        }
    }))
    .unwrap_or_else(|_| to_c_string("panic in set_vcam".into()))
}

/// Zero-dependency Android JNI entry point called from `CameraPlugin.kt`'s MediaCodec callback.
#[cfg(target_os = "android")]
mod android_jni {
    use super::*;

    type JniEnv = *mut *const JniNativeInterface;
    type JByteArray = *mut c_void;

    #[repr(C)]
    pub(crate) struct JniNativeInterface {
        _reserved: [*const c_void; 184],
        get_byte_array_elements: unsafe extern "C" fn(JniEnv, JByteArray, *mut u8) -> *mut i8,
        _skip: [*const c_void; 7],
        release_byte_array_elements: unsafe extern "C" fn(JniEnv, JByteArray, *mut i8, i32),
    }

    #[unsafe(no_mangle)]
    #[allow(private_interfaces)]
    pub unsafe extern "C" fn Java_dev_opencam_opencam_CameraPlugin_nativePushFrame(
        env: JniEnv,
        _class: *mut c_void,
        handle: i64,
        codec_id: i32,
        width: i32,
        height: i32,
        rotation: i32,
        keyframe: u8,
        pts_us: i64,
        data: JByteArray,
        len: i32,
    ) -> u8 {
        if env.is_null() || handle == 0 || data.is_null() || len <= 0 {
            return 0;
        }
        // SAFETY: JVM guarantees valid `JNIEnv*` and `jbyteArray` for the call duration.
        let vtable = unsafe { &**env };
        let elems = unsafe { (vtable.get_byte_array_elements)(env, data, ptr::null_mut()) };
        if elems.is_null() {
            return 0;
        }
        let ok = unsafe {
            opencam_push_host_frame(
                handle as EngineHandle,
                codec_id as u8,
                width as u16,
                height as u16,
                rotation as u8,
                keyframe,
                pts_us as u64,
                elems.cast::<u8>(),
                len as usize,
            )
        };
        // JNI_ABORT (2): read-only access, no copy-back needed.
        // SAFETY: Matches `get_byte_array_elements` above.
        unsafe { (vtable.release_byte_array_elements)(env, data, elems, 2) };
        u8::from(ok != 0)
    }
}
