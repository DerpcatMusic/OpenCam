import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ffi.dart';
import 'models.dart';

enum StudioTab { looks, camera, scopes, connect }

enum AppRole { desktop, phone }

/// Central studio state driving the zero-copy external texture, shaders, and QUIC core.
class StudioController extends ChangeNotifier {
  static const _textureChannel = MethodChannel('opencam/texture');
  static const _cameraChannel = MethodChannel('opencam/camera');

  OpenCamCore? _core;
  Timer? _telemetryTimer;

  int? textureId;
  AppRole role = (Platform.isAndroid || Platform.isIOS)
      ? AppRole.phone
      : AppRole.desktop;
  StudioTab? activeTab;
  bool hudVisible = true;
  bool showGrid = false;
  String activePreset = 'Natural';

  LookState look = const LookState();
  CameraState camera = const CameraState();
  TelemetryState telemetry = const TelemetryState();
  List<DiscoveredPeer> peers = const [];
  String pairingUri = '';
  String statusMessage = '';
  bool coreReady = false;

  Future<void> init() async {
    _core = OpenCamCore.tryOpen();
    coreReady = _core != null;

    if (role == AppRole.desktop && _core != null) {
      await _attachDesktopTexture();
      _core!.startDemo(width: 1280, height: 720);
      statusMessage = 'Studio preview ready — pair a phone in Connect';
    } else if (role == AppRole.phone) {
      await _startPhoneHost();
    } else {
      statusMessage = 'Native core library not found (UI preview mode)';
    }

    _telemetryTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _pollTelemetry(),
    );
    _pollTelemetry();
    notifyListeners();
  }

  Future<void> _attachDesktopTexture() async {
    if (_core == null) return;
    try {
      final id = await _textureChannel.invokeMethod<int>(
        'attach',
        _core!.handleAddress,
      );
      textureId = id;
    } catch (e) {
      statusMessage = 'Texture bridge unavailable: $e';
    }
  }

  Future<void> _startPhoneHost() async {
    final port = _core?.startHost('OpenCam Phone') ?? 4938;
    pairingUri = _core?.pairingUri('OpenCam Phone', port) ??
        'opencam2://127.0.0.1:$port';
    try {
      final id = await _cameraChannel.invokeMethod<int>('start', {
        'handle': _core?.handleAddress ?? 0,
        'width': camera.width,
        'height': camera.height,
        'fps': camera.fps,
        'codec': camera.codec,
        'bitrateKbps': camera.bitrateKbps,
      });
      if (id != null) textureId = id;
    } on PlatformException catch (e) {
      // Keep the QUIC host alive when Android is prompting for camera permission.
      statusMessage = e.message ?? 'Camera permission required';
    } on MissingPluginException {
      // Desktop previewing Phone role has no mobile camera plugin; keep QR host live.
      statusMessage = 'Hosting QUIC QR on port $port (no mobile camera on desktop)';
    }
    notifyListeners();
  }

  void _pollTelemetry() {
    if (_core == null) return;
    telemetry = _core!.telemetry();
    peers = _core!.discoveredPeers();
    notifyListeners();
  }

  void toggleTab(StudioTab tab) {
    activeTab = activeTab == tab ? null : tab;
    hudVisible = true;
    notifyListeners();
  }

  void closePanel() {
    if (activeTab == null) return;
    activeTab = null;
    notifyListeners();
  }

  void toggleHud() {
    hudVisible = !hudVisible;
    if (!hudVisible) activeTab = null;
    notifyListeners();
  }

  void toggleGrid() {
    showGrid = !showGrid;
    notifyListeners();
  }

  void applyPreset(LookPreset preset) {
    activePreset = preset.name;
    look = preset.look.copyWith(
      peaking: look.peaking,
      zebra: look.zebra,
      mirror: look.mirror,
      rotationTurns: look.rotationTurns,
    );
    _core?.setLook(look);
    notifyListeners();
  }

  void updateLook(LookState next, {bool clearPreset = true}) {
    look = next;
    if (clearPreset) activePreset = 'Custom';
    _core?.setLook(look);
    notifyListeners();
  }

  void resetLook() {
    applyPreset(kLookPresets.first);
  }

  void updateCamera(CameraState next) {
    camera = next;
    _core?.setCameraSettings(camera);
    if (role == AppRole.phone) {
      _cameraChannel.invokeMethod('update', {
        'width': next.width,
        'height': next.height,
        'fps': next.fps,
        'codec': next.codec,
        'bitrateKbps': next.bitrateKbps,
        'zoom': next.zoom,
        'torch': next.torch,
        'autoExposure': next.autoExposure,
        'iso': next.iso,
        'shutterUs': next.shutterUs,
        'autoFocus': next.autoFocus,
        'focusDistance': next.focusDistance,
      }).catchError((_) {});
    }
    notifyListeners();
  }

  Future<void> switchRole(AppRole next) async {
    if (role == next) return;
    if (role == AppRole.phone) {
      await _cameraChannel.invokeMethod('stop').catchError((_) {});
      textureId = null;
    }
    role = next;
    _core?.disconnect();
    if (role == AppRole.phone) {
      await _startPhoneHost();
    } else {
      pairingUri = '';
      await _attachDesktopTexture();
      _core?.startDemo(width: 1280, height: 720);
    }
    notifyListeners();
  }

  void connectPeer(DiscoveredPeer peer) {
    final err = _core?.connectPeer(peer) ?? 'Core unavailable';
    statusMessage = err.isEmpty ? 'Connecting to ${peer.name}…' : err;
    notifyListeners();
  }

  void connectUri(String uri) {
    final err = _core?.connectUri(uri) ?? 'Core unavailable';
    statusMessage = err.isEmpty ? 'Connecting via QUIC…' : err;
    notifyListeners();
  }

  void connectUsb() {
    final err = _core?.connectUsb() ?? 'Core unavailable';
    statusMessage = err.isEmpty ? 'Connecting over USB…' : err;
    notifyListeners();
  }

  void startStudioDemo() {
    _core?.startDemo(width: 1280, height: 720);
    statusMessage = 'Studio test sensor active';
    notifyListeners();
  }

  void toggleVcam() {
    final next = !telemetry.vcamActive;
    final err = _core?.setVcam(next) ?? 'Core unavailable';
    statusMessage = err.isEmpty
        ? (next ? 'Virtual camera active' : 'Virtual camera stopped')
        : err;
    _pollTelemetry();
  }

  @override
  void dispose() {
    _telemetryTimer?.cancel();
    _core?.disconnect();
    final core = _core;
    _core = null;
    Future.wait([
      _textureChannel.invokeMethod('detach').catchError((_) {}),
      _cameraChannel.invokeMethod('stop').catchError((_) {}),
    ]).whenComplete(() => core?.dispose());
    super.dispose();
  }
}
