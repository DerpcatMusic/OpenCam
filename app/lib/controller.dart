import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ffi.dart';
import 'models.dart';

enum StudioTab { connect, looks, camera, scopes, output }

enum AppRole { desktop, phone }

/// Central studio controller: manages desktop QR receiver, phone QR scanner/streamer,
/// Simple vs. Pro (Camo-grade) UI modes, full-sensor & custom resolutions, zero-copy
/// external textures, WGSL look parameters, and OS virtual camera readiness.
class StudioController extends ChangeNotifier {
  static const _textureChannel = MethodChannel('opencam/texture');
  static const _cameraChannel = MethodChannel('opencam/camera');

  OpenCamCore? _core;
  Timer? _telemetryTimer;
  int _pollTick = 0;
  String _lastSyncedRemoteSettingsJson = '';

  int? textureId;
  AppRole role = (Platform.isAndroid || Platform.isIOS)
      ? AppRole.phone
      : AppRole.desktop;
  StudioTab? activeTab = StudioTab.connect;
  bool proMode = false;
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

  LensInfo? get activeLens {
    if (telemetry.lenses.isEmpty) return null;
    for (final l in telemetry.lenses) {
      if (l.id == camera.lensId) return l;
    }
    return telemetry.lenses.first;
  }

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
    // Enumerate real phone Camera2 lenses & full-sensor resolutions first.
    try {
      final raw = await _cameraChannel.invokeMethod<List<dynamic>>('getLenses');
      if (raw != null && raw.isNotEmpty) {
        final lenses = raw
            .whereType<Map<dynamic, dynamic>>()
            .map((m) => LensInfo.fromJson(Map<String, dynamic>.from(m)))
            .toList();
        _core?.setLocalLenses(lenses);
      }
    } catch (_) {}

    final port = _core?.startHost('OpenCam Phone') ?? 4938;
    pairingUri =
        _core?.pairingUri('OpenCam Phone', port) ?? 'opencam2://127.0.0.1:$port';
    try {
      final id = await _cameraChannel.invokeMethod<int>('start', {
        'handle': _core?.handleAddress ?? 0,
        ...camera.toMap(),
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

    // When running on Phone, apply remote settings pushed from Desktop PC live.
    if (role == AppRole.phone && telemetry.activeSettings != null) {
      final remoteJson = telemetry.activeSettings!.toJsonString();
      if (remoteJson != _lastSyncedRemoteSettingsJson) {
        _lastSyncedRemoteSettingsJson = remoteJson;
        camera = telemetry.activeSettings!;
        _cameraChannel.invokeMethod('update', camera.toMap()).catchError((_) {});
      }
    }
    notifyListeners();
  }

  void _pollEnv() {
    if (_core == null) return;
    env = _core!.envStatus();
    notifyListeners();
  }

  void setProMode(bool enabled) {
    if (proMode == enabled) return;
    proMode = enabled;
    if (!proMode && activeTab == StudioTab.scopes) {
      activeTab = StudioTab.looks;
    }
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

  void resetCamera() {
    updateCamera(const CameraState());
    updateLook(
      look.copyWith(mirror: false, rotationTurns: 0),
      clearPreset: false,
    );
  }

  void applyCustomResolution(int width, int height, {bool fullSensor = false}) {
    final w = (width.clamp(320, 4096) & ~1);
    final h = (height.clamp(240, 3072) & ~1);
    updateCamera(camera.copyWith(
      width: w,
      height: h,
      fullSensor: fullSensor,
    ));
  }

  void setFullSensor(bool enabled) {
    final lens = activeLens;
    if (enabled && lens != null && lens.sensorWidth > 0 && lens.sensorHeight > 0) {
      updateCamera(camera.copyWith(
        width: lens.sensorWidth & ~1,
        height: lens.sensorHeight & ~1,
        fullSensor: true,
      ));
    } else {
      updateCamera(camera.copyWith(
        width: enabled ? 1920 : 1920,
        height: enabled ? 1440 : 1080,
        fullSensor: enabled,
      ));
    }
  }

  void updateCamera(CameraState next) {
    camera = next;
    _core?.setCameraSettings(camera);
    if (role == AppRole.phone) {
      _lastSyncedRemoteSettingsJson = camera.toJsonString();
      _cameraChannel.invokeMethod('update', next.toMap()).catchError((_) {});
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
      _core?.setCameraSettings(camera);
      _core?.startDemo(width: camera.width, height: camera.height);
      statusMessage = 'Test sensor active — try Looks, Full Sensor & Custom Resolutions';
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
