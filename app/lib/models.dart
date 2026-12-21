import 'dart:convert';

/// Immutable GPU shader look & scope settings synchronized 1:1 with Rust `LookParams`.
class LookState {
  const LookState({
    this.exposure = 0.0,
    this.contrast = 1.0,
    this.saturation = 1.0,
    this.warmth = 0.0,
    this.tint = 0.0,
    this.sharpen = 0.0,
    this.vignette = 0.0,
    this.distortion = 0.0,
    this.peaking = 0.0,
    this.zebra = 0.0,
    this.mirror = false,
    this.rotationTurns = 0,
  });

  final double exposure;
  final double contrast;
  final double saturation;
  final double warmth;
  final double tint;
  final double sharpen;
  final double vignette;
  final double distortion;
  final double peaking;
  final double zebra;
  final bool mirror;
  final int rotationTurns;

  LookState copyWith({
    double? exposure,
    double? contrast,
    double? saturation,
    double? warmth,
    double? tint,
    double? sharpen,
    double? vignette,
    double? distortion,
    double? peaking,
    double? zebra,
    bool? mirror,
    int? rotationTurns,
  }) =>
      LookState(
        exposure: exposure ?? this.exposure,
        contrast: contrast ?? this.contrast,
        saturation: saturation ?? this.saturation,
        warmth: warmth ?? this.warmth,
        tint: tint ?? this.tint,
        sharpen: sharpen ?? this.sharpen,
        vignette: vignette ?? this.vignette,
        distortion: distortion ?? this.distortion,
        peaking: peaking ?? this.peaking,
        zebra: zebra ?? this.zebra,
        mirror: mirror ?? this.mirror,
        rotationTurns: rotationTurns ?? this.rotationTurns,
      );
}

class LookPreset {
  const LookPreset(this.name, this.swatch, this.look);
  final String name;
  final int swatch;
  final LookState look;
}

const kLookPresets = <LookPreset>[
  LookPreset('Natural', 0xFF8E95A3, LookState()),
  LookPreset(
    'Cinema',
    0xFF4A7B8C,
    LookState(
      exposure: -0.08,
      contrast: 1.18,
      saturation: 0.90,
      warmth: 0.14,
      vignette: 0.34,
      sharpen: 0.25,
    ),
  ),
  LookPreset(
    'Crisp',
    0xFF66B2FF,
    LookState(
      exposure: 0.08,
      contrast: 1.10,
      saturation: 1.06,
      sharpen: 0.60,
    ),
  ),
  LookPreset(
    'Warm Studio',
    0xFFE29B63,
    LookState(
      exposure: 0.12,
      contrast: 1.06,
      saturation: 1.08,
      warmth: 0.34,
      vignette: 0.22,
      sharpen: 0.20,
    ),
  ),
  LookPreset(
    'Noir',
    0xFF52525B,
    LookState(
      contrast: 1.32,
      saturation: 0.0,
      vignette: 0.42,
      sharpen: 0.35,
    ),
  ),
  LookPreset(
    'Vivid',
    0xFF4CE0B3,
    LookState(
      exposure: 0.05,
      contrast: 1.14,
      saturation: 1.32,
      sharpen: 0.30,
    ),
  ),
];

/// Camera capture settings sent over the QUIC control channel.
class CameraState {
  const CameraState({
    this.lensId = '0',
    this.width = 1920,
    this.height = 1080,
    this.fps = 60,
    this.codec = 'hevc',
    this.bitrateKbps = 14000,
    this.zoom = 1.0,
    this.torch = false,
    this.autoExposure = true,
    this.iso = 200,
    this.shutterUs = 16666,
    this.autoFocus = true,
    this.focusDistance = 0.0,
    this.stabilization = true,
  });

  final String lensId;
  final int width;
  final int height;
  final int fps;
  final String codec;
  final int bitrateKbps;
  final double zoom;
  final bool torch;
  final bool autoExposure;
  final int iso;
  final int shutterUs;
  final bool autoFocus;
  final double focusDistance;
  final bool stabilization;

  CameraState copyWith({
    String? lensId,
    int? width,
    int? height,
    int? fps,
    String? codec,
    int? bitrateKbps,
    double? zoom,
    bool? torch,
    bool? autoExposure,
    int? iso,
    int? shutterUs,
    bool? autoFocus,
    double? focusDistance,
    bool? stabilization,
  }) =>
      CameraState(
        lensId: lensId ?? this.lensId,
        width: width ?? this.width,
        height: height ?? this.height,
        fps: fps ?? this.fps,
        codec: codec ?? this.codec,
        bitrateKbps: bitrateKbps ?? this.bitrateKbps,
        zoom: zoom ?? this.zoom,
        torch: torch ?? this.torch,
        autoExposure: autoExposure ?? this.autoExposure,
        iso: iso ?? this.iso,
        shutterUs: shutterUs ?? this.shutterUs,
        autoFocus: autoFocus ?? this.autoFocus,
        focusDistance: focusDistance ?? this.focusDistance,
        stabilization: stabilization ?? this.stabilization,
      );

  String toJsonString() => jsonEncode({
        'lensId': lensId,
        'width': width,
        'height': height,
        'fps': fps,
        'codec': codec,
        'bitrateKbps': bitrateKbps,
        'zoom': zoom,
        'torch': torch,
        'autoExposure': autoExposure,
        'iso': iso,
        'shutterUs': shutterUs,
        'autoFocus': autoFocus,
        'focusDistance': focusDistance,
        'stabilization': stabilization,
      });
}

/// Live telemetry snapshot from `opencam-core`.
class TelemetryState {
  const TelemetryState({
    this.connected = false,
    this.mode = 'idle',
    this.peerName = '',
    this.peerAddr = '',
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.rttMs = 0,
    this.bitrateMbps = 0,
    this.framesReceived = 0,
    this.framesDropped = 0,
    this.gpuBackend = '',
    this.vcamActive = false,
    this.vcamDevice = '',
    this.lastError = '',
  });

  final bool connected;
  final String mode;
  final String peerName;
  final String peerAddr;
  final int width;
  final int height;
  final double fps;
  final double rttMs;
  final double bitrateMbps;
  final int framesReceived;
  final int framesDropped;
  final String gpuBackend;
  final bool vcamActive;
  final String vcamDevice;
  final String lastError;

  factory TelemetryState.fromJson(Map<String, dynamic> m) => TelemetryState(
        connected: m['connected'] == true,
        mode: (m['mode'] ?? 'idle') as String,
        peerName: (m['peerName'] ?? '') as String,
        peerAddr: (m['peerAddr'] ?? '') as String,
        width: (m['width'] as num?)?.toInt() ?? 0,
        height: (m['height'] as num?)?.toInt() ?? 0,
        fps: (m['fps'] as num?)?.toDouble() ?? 0,
        rttMs: (m['rttMs'] as num?)?.toDouble() ?? 0,
        bitrateMbps: (m['bitrateMbps'] as num?)?.toDouble() ?? 0,
        framesReceived: (m['framesReceived'] as num?)?.toInt() ?? 0,
        framesDropped: (m['framesDropped'] as num?)?.toInt() ?? 0,
        gpuBackend: (m['gpuBackend'] ?? '') as String,
        vcamActive: m['vcamActive'] == true,
        vcamDevice: (m['vcamDevice'] ?? '') as String,
        lastError: (m['lastError'] ?? '') as String,
      );
}

class DiscoveredPeer {
  const DiscoveredPeer({
    required this.name,
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.transport,
  });

  final String name;
  final String host;
  final int port;
  final String fingerprint;
  final String transport;

  factory DiscoveredPeer.fromJson(Map<String, dynamic> m) => DiscoveredPeer(
        name: (m['name'] ?? 'OpenCam') as String,
        host: (m['host'] ?? '') as String,
        port: (m['port'] as num?)?.toInt() ?? 4938,
        fingerprint: (m['fingerprint'] ?? '') as String,
        transport: (m['transport'] ?? 'wifi') as String,
      );
}

class VcamEnvStatus {
  const VcamEnvStatus({
    this.os = 'linux',
    this.ready = false,
    this.device = '',
    this.summary = '',
    this.setupCommand = '',
  });

  final String os;
  final bool ready;
  final String device;
  final String summary;
  final String setupCommand;

  factory VcamEnvStatus.fromJson(Map<String, dynamic> m) => VcamEnvStatus(
        os: (m['os'] ?? 'linux') as String,
        ready: m['ready'] == true,
        device: (m['device'] ?? '') as String,
        summary: (m['summary'] ?? '') as String,
        setupCommand: (m['setupCommand'] ?? '') as String,
      );
}

class EnvStatus {
  const EnvStatus({
    this.vcam = const VcamEnvStatus(),
    this.usbPhone = '',
    this.hasWifi = false,
    this.hasTailscale = false,
  });

  final VcamEnvStatus vcam;
  final String usbPhone;
  final bool hasWifi;
  final bool hasTailscale;

  factory EnvStatus.fromJson(Map<String, dynamic> m) => EnvStatus(
        vcam: m['vcam'] is Map<String, dynamic>
            ? VcamEnvStatus.fromJson(m['vcam'] as Map<String, dynamic>)
            : const VcamEnvStatus(),
        usbPhone: (m['usbPhone'] ?? '') as String,
        hasWifi: m['hasWifi'] == true,
        hasTailscale: m['hasTailscale'] == true,
      );
}
