import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'models.dart';

/// Exact C-ABI mirror of Rust `#[repr(C)] struct LookParams`.
final class NativeLookParams extends ffi.Struct {
  @ffi.Float()
  external double exposure;
  @ffi.Float()
  external double contrast;
  @ffi.Float()
  external double saturation;
  @ffi.Float()
  external double warmth;
  @ffi.Float()
  external double tint;
  @ffi.Float()
  external double sharpen;
  @ffi.Float()
  external double vignette;
  @ffi.Float()
  external double distortion;
  @ffi.Float()
  external double peaking;
  @ffi.Float()
  external double zebra;
  @ffi.Float()
  external double mirror;
  @ffi.Float()
  external double rotation;
}

typedef _CreateNative = ffi.Pointer<ffi.Void> Function();
typedef _DestroyNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _DestroyDart = void Function(ffi.Pointer<ffi.Void>);
typedef _StringFreeNative = ffi.Void Function(ffi.Pointer<Utf8>);
typedef _StringFreeDart = void Function(ffi.Pointer<Utf8>);
typedef _SetLookNative = ffi.Void Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<NativeLookParams>);
typedef _SetLookDart = void Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<NativeLookParams>);
typedef _SetSettingsNative = ffi.Int32 Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);
typedef _SetSettingsDart = int Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);
typedef _JsonQueryNative = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>);
typedef _PairingUriNative = ffi.Pointer<Utf8> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Uint16);
typedef _PairingUriDart = ffi.Pointer<Utf8> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, int);
typedef _ConnectUriNative = ffi.Pointer<Utf8> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);
typedef _ConnectNative = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>,
    ffi.Pointer<Utf8>, ffi.Uint16, ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);
typedef _ConnectDart = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>,
    ffi.Pointer<Utf8>, int, ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);
typedef _StartHostNative = ffi.Uint16 Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Uint16);
typedef _StartHostDart = int Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, int);
typedef _StreamToUriNative = ffi.Pointer<Utf8> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);
typedef _StartDemoNative = ffi.Void Function(
    ffi.Pointer<ffi.Void>, ffi.Uint32, ffi.Uint32);
typedef _StartDemoDart = void Function(ffi.Pointer<ffi.Void>, int, int);
typedef _SetVcamNative = ffi.Pointer<Utf8> Function(
    ffi.Pointer<ffi.Void>, ffi.Uint8, ffi.Pointer<Utf8>);
typedef _SetVcamDart = ffi.Pointer<Utf8> Function(
    ffi.Pointer<ffi.Void>, int, ffi.Pointer<Utf8>);

/// Lean, zero-codegen `dart:ffi` wrapper around `libopencam_core`.
class OpenCamCore {
  OpenCamCore._(this._lib) {
    _create = _lib.lookupFunction<_CreateNative, _CreateNative>('opencam_create');
    _destroy =
        _lib.lookupFunction<_DestroyNative, _DestroyDart>('opencam_destroy');
    _stringFree = _lib.lookupFunction<_StringFreeNative, _StringFreeDart>(
        'opencam_string_free');
    _setLook =
        _lib.lookupFunction<_SetLookNative, _SetLookDart>('opencam_set_look');
    _setSettings = _lib.lookupFunction<_SetSettingsNative, _SetSettingsDart>(
        'opencam_set_settings_json');
    _setLenses = _lib.lookupFunction<_SetSettingsNative, _SetSettingsDart>(
        'opencam_set_lenses_json');
    _telemetryJson = _lib.lookupFunction<_JsonQueryNative, _JsonQueryNative>(
        'opencam_telemetry_json');
    _peersJson = _lib.lookupFunction<_JsonQueryNative, _JsonQueryNative>(
        'opencam_peers_json');
    _pairingUri = _lib.lookupFunction<_PairingUriNative, _PairingUriDart>(
        'opencam_pairing_uri');
    _connectUri = _lib.lookupFunction<_ConnectUriNative, _ConnectUriNative>(
        'opencam_connect_uri');
    _connect =
        _lib.lookupFunction<_ConnectNative, _ConnectDart>('opencam_connect');
    _connectUsb = _lib.lookupFunction<_JsonQueryNative, _JsonQueryNative>(
        'opencam_connect_usb');
    _startHost = _lib.lookupFunction<_StartHostNative, _StartHostDart>(
        'opencam_start_host');
    _startReceiver = _lib.lookupFunction<_StartHostNative, _StartHostDart>(
        'opencam_start_receiver');
    _streamToUri =
        _lib.lookupFunction<_StreamToUriNative, _StreamToUriNative>(
            'opencam_stream_to_uri');
    _envJson = _lib.lookupFunction<_JsonQueryNative, _JsonQueryNative>(
        'opencam_env_json');
    _startDemo = _lib.lookupFunction<_StartDemoNative, _StartDemoDart>(
        'opencam_start_demo');
    _disconnect =
        _lib.lookupFunction<_DestroyNative, _DestroyDart>('opencam_disconnect');
    _setVcam =
        _lib.lookupFunction<_SetVcamNative, _SetVcamDart>('opencam_set_vcam');

    _handle = _create();
    if (_handle == ffi.nullptr) {
      throw StateError('opencam_create() returned null');
    }
  }

  final ffi.DynamicLibrary _lib;
  late final ffi.Pointer<ffi.Void> _handle;
  bool _disposed = false;

  late final _CreateNative _create;
  late final _DestroyDart _destroy;
  late final _StringFreeDart _stringFree;
  late final _SetLookDart _setLook;
  late final _SetSettingsDart _setSettings;
  late final _SetSettingsDart _setLenses;
  late final _JsonQueryNative _telemetryJson;
  late final _JsonQueryNative _peersJson;
  late final _PairingUriDart _pairingUri;
  late final _ConnectUriNative _connectUri;
  late final _ConnectDart _connect;
  late final _JsonQueryNative _connectUsb;
  late final _StartHostDart _startHost;
  late final _StartHostDart _startReceiver;
  late final _StreamToUriNative _streamToUri;
  late final _JsonQueryNative _envJson;
  late final _StartDemoDart _startDemo;
  late final _DestroyDart _disconnect;
  late final _SetVcamDart _setVcam;

  /// Raw handle address passed to native external-texture plugins.
  int get handleAddress => _handle.address;

  static OpenCamCore? tryOpen() {
    try {
      return OpenCamCore._(_openLibrary());
    } catch (_) {
      return null;
    }
  }

  static ffi.DynamicLibrary _openLibrary() {
    if (Platform.isLinux) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      for (final candidate in [
        '$exeDir/lib/libopencam_core.so',
        'libopencam_core.so',
        '../target/release/libopencam_core.so',
        '../target/debug/libopencam_core.so',
      ]) {
        try {
          return ffi.DynamicLibrary.open(candidate);
        } catch (_) {}
      }
      return ffi.DynamicLibrary.open('libopencam_core.so');
    }
    if (Platform.isAndroid) {
      return ffi.DynamicLibrary.open('libopencam_core.so');
    }
    if (Platform.isMacOS) {
      return ffi.DynamicLibrary.open('libopencam_core.dylib');
    }
    if (Platform.isWindows) {
      return ffi.DynamicLibrary.open('opencam_core.dll');
    }
    return ffi.DynamicLibrary.process();
  }

  String _takeString(ffi.Pointer<Utf8> ptr) {
    if (ptr == ffi.nullptr) return '';
    try {
      return ptr.toDartString();
    } finally {
      _stringFree(ptr);
    }
  }

  void setLook(LookState look) {
    if (_disposed) return;
    final ptr = calloc<NativeLookParams>();
    try {
      ptr.ref
        ..exposure = look.exposure
        ..contrast = look.contrast
        ..saturation = look.saturation
        ..warmth = look.warmth
        ..tint = look.tint
        ..sharpen = look.sharpen
        ..vignette = look.vignette
        ..distortion = look.distortion
        ..peaking = look.peaking
        ..zebra = look.zebra
        ..mirror = look.mirror ? 1.0 : 0.0
        ..rotation = look.rotationTurns.toDouble();
      _setLook(_handle, ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  void setCameraSettings(CameraState settings) {
    if (_disposed) return;
    final ptr = settings.toJsonString().toNativeUtf8();
    try {
      _setSettings(_handle, ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  void setLocalLenses(List<LensInfo> lenses) {
    if (_disposed) return;
    final jsonStr = jsonEncode(lenses.map((l) => l.toJson()).toList());
    final ptr = jsonStr.toNativeUtf8();
    try {
      _setLenses(_handle, ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  TelemetryState telemetry() {
    if (_disposed) return const TelemetryState();
    final raw = _takeString(_telemetryJson(_handle));
    if (raw.isEmpty) return const TelemetryState();
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return TelemetryState.fromJson(map);
  }

  List<DiscoveredPeer> discoveredPeers() {
    if (_disposed) return const [];
    final raw = _takeString(_peersJson(_handle));
    if (raw.isEmpty) return const [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((e) => DiscoveredPeer.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  String pairingUri(String name, int port) {
    if (_disposed) return '';
    final ptr = name.toNativeUtf8();
    try {
      return _takeString(_pairingUri(_handle, ptr, port));
    } finally {
      calloc.free(ptr);
    }
  }

  String connectUri(String uri) {
    if (_disposed) return 'engine disposed';
    final ptr = uri.toNativeUtf8();
    try {
      return _takeString(_connectUri(_handle, ptr));
    } finally {
      calloc.free(ptr);
    }
  }

  String connectPeer(DiscoveredPeer peer) {
    if (_disposed) return 'engine disposed';
    final h = peer.host.toNativeUtf8();
    final fp = peer.fingerprint.toNativeUtf8();
    final n = peer.name.toNativeUtf8();
    try {
      return _takeString(_connect(_handle, h, peer.port, fp, n));
    } finally {
      calloc.free(h);
      calloc.free(fp);
      calloc.free(n);
    }
  }

  String connectUsb() {
    if (_disposed) return 'engine disposed';
    return _takeString(_connectUsb(_handle));
  }

  int startHost(String name, {int port = 4938}) {
    if (_disposed) return 0;
    final ptr = name.toNativeUtf8();
    try {
      return _startHost(_handle, ptr, port);
    } finally {
      calloc.free(ptr);
    }
  }

  int startReceiver(String name, {int port = 4938}) {
    if (_disposed) return 0;
    final ptr = name.toNativeUtf8();
    try {
      return _startReceiver(_handle, ptr, port);
    } finally {
      calloc.free(ptr);
    }
  }

  String streamToUri(String name, String uri) {
    if (_disposed) return 'engine disposed';
    final n = name.toNativeUtf8();
    final u = uri.toNativeUtf8();
    try {
      return _takeString(_streamToUri(_handle, n, u));
    } finally {
      calloc.free(n);
      calloc.free(u);
    }
  }

  EnvStatus envStatus() {
    if (_disposed) return const EnvStatus();
    final raw = _takeString(_envJson(_handle));
    if (raw.isEmpty) return const EnvStatus();
    return EnvStatus.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  void startDemo({int width = 1280, int height = 720}) {
    if (_disposed) return;
    _startDemo(_handle, width, height);
  }

  void disconnect() {
    if (_disposed) return;
    _disconnect(_handle);
  }

  String setVcam(bool enabled, {String device = 'auto'}) {
    if (_disposed) return 'engine disposed';
    final ptr = device.toNativeUtf8();
    try {
      return _takeString(_setVcam(_handle, enabled ? 1 : 0, ptr));
    } finally {
      calloc.free(ptr);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _destroy(_handle);
  }
}
