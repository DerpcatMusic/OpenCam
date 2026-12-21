import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ffi.dart';
import 'models.dart';

enum StudioTab { connect, looks, camera, scopes, output }

enum AppRole { desktop, phone }

/// Central studio controller: manages desktop QR receiver, phone QR scanner/streamer,
/// zero-copy external textures, WGSL look parameters, and OS virtual camera readiness.
class StudioController extends ChangeNotifier {
  static const _textureChannel = MethodChannel('opencam/texture');
  static const _cameraChannel = MethodChannel('opencam/camera');

  OpenCamCore? _core;
  Timer? _telemetryTimer;
  int _pollTick = 0;

  int? textureId;
  AppRole role = (Platform.isAndroid || Platform.isIOS)
      ? AppRole.phone
      : AppRole.desktop;
  StudioTab? activeTab = StudioTab.connect;
  bool showGrid = false;
  bool scanningQr = false;
  String activePreset = 'Natural';

  LookState look = const LookState();
  CameraState camera = const CameraState();
  TelemetryState telemetry = const TelemetryState();
  EnvStatus env = const EnvStatus();
  List<DiscoveredPeer> peers = const [];
  String pairingUri = '';
  String statusMessage = '';
  bool coreReady = false;

  bool get hasLiveVideo =>
      textureId != null &&
      (telemetry.connected ||
          telemetry.mode == 'studio-demo' ||
          role == AppRole.phone);

  Future<void> init() async {
    _core = OpenCamCore.tryOpen();
    coreReady = _core != null;

    _cameraChannel.setMethodCallHandler(_onCameraCallback);

    if (role == AppRole.desktop) {
      await _attachDesktopTexture();
      _startDesktopReceiver();
    } else {
      await _startPhoneHost();
    }

    _pollEnv();
    _telemetryTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _onTick(),
    );
    _pollTelemetry();
    notifyListeners();
  }

  Future<dynamic> _onCameraCallback(MethodCall call) async {
    if (call.method == 'onQrScanned') {
      final uri = (call.arguments as String?)?.trim() ?? '';
      if (uri.startsWith('opencam2://')) {
        scanningQr = false;
        streamToPcUri(uri);
      }
    }
    return null;
  }

  void _startDesktopReceiver() {
    final hostName = Platform.localHostname.isNotEmpty
        ? Platform.localHostname
        : 'OpenCam-PC';
    final port = _core?.startReceiver(hostName) ?? 4938;
    pairingUri =
        _core?.pairingUri(hostName, port) ?? 'opencam2://127.0.0.1:$port';
    statusMessage = 'Ready — scan the QR code with OpenCam on your phone';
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
      statusMessage = 'Preview texture bridge unavailable: $e';
    }
  }

  Future<void> _startPhoneHost() async {
    final port = _core?.startHost('OpenCam Phone') ?? 4938;
    pairingUri =
        _core?.pairingUri('OpenCam Phone', port) ?? 'opencam2://127.0.0.1:$port';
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
      statusMessage = e.message ?? 'Camera permission required';
    } on MissingPluginException {
      statusMessage = 'Hosting QUIC on port $port (no mobile camera on PC)';
    }
    notifyListeners();
  }

  void _onTick() {
    _pollTick++;
    _pollTelemetry();
    if (_pollTick % 6 == 0) {
      _pollEnv();
    }
  }

  void _pollTelemetry() {
    if (_core == null) return;
    telemetry = _core!.telemetry();
    peers = _core!.discoveredPeers();
    notifyListeners();
  }

  void _pollEnv() {
    if (_core == null) return;
    env = _core!.envStatus();
    notifyListeners();
  }

  void selectTab(StudioTab tab) {
    activeTab = activeTab == tab ? null : tab;
    notifyListeners();
  }

  void openTab(StudioTab tab) {
    activeTab = tab;
    notifyListeners();
  }

  void closePanel() {
    if (activeTab == null) return;
    activeTab = null;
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

  void resetLook() => applyPreset(kLookPresets.first);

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
      scanningQr = false;
      await _cameraChannel.invokeMethod('stop').catchError((_) {});
      textureId = null;
    }
    role = next;
    _core?.disconnect();
    if (role == AppRole.phone) {
      await _startPhoneHost();
    } else {
      await _attachDesktopTexture();
      _startDesktopReceiver();
    }
    notifyListeners();
  }

  Future<void> toggleQrScan() async {
    scanningQr = !scanningQr;
    try {
      await _cameraChannel.invokeMethod('setQrScan', scanningQr);
    } catch (_) {
      scanningQr = false;
      statusMessage = 'QR camera scanner is available on Android/iOS';
    }
    notifyListeners();
  }

  void streamToPcUri(String uri) {
    final err = _core?.streamToUri('OpenCam Phone', uri) ?? 'Core unavailable';
    statusMessage = err.isEmpty ? 'Streaming to PC…' : err;
    notifyListeners();
  }

  void connectPeer(DiscoveredPeer peer) {
    final err = _core?.connectPeer(peer) ?? 'Core unavailable';
    statusMessage = err.isEmpty ? 'Connecting to ${peer.name}…' : err;
    notifyListeners();
  }

  void connectUri(String uri) {
    final err = _core?.connectUri(uri) ?? 'Core unavailable';
    statusMessage = err.isEmpty ? 'Connecting…' : err;
    notifyListeners();
  }

  void connectUsb() {
    final err = _core?.connectUsb() ?? 'Core unavailable';
    statusMessage = err.isEmpty ? 'Connecting over USB…' : err;
    notifyListeners();
  }

  void toggleStudioDemo() {
    if (telemetry.mode == 'studio-demo') {
      _startDesktopReceiver();
    } else {
      _core?.startDemo(width: 1280, height: 720);
      statusMessage = 'Test sensor active — try Looks & Shaders';
    }
    _pollTelemetry();
  }

  void disconnectToQr() {
    _startDesktopReceiver();
    _pollTelemetry();
  }

  void toggleVcam() {
    final next = !telemetry.vcamActive;
    final err = _core?.setVcam(next) ?? 'Core unavailable';
    statusMessage = err.isEmpty
        ? (next ? 'Virtual camera active' : 'Virtual camera stopped')
        : err;
    _pollEnv();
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
