import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../controller.dart';
import '../theme.dart';
import 'spectrum_icons.dart';
import 'studio_dock.dart';

/// Native mobile phone camera companion view:
/// full-bleed live Camera2 viewfinder, instant permission handling,
/// floating HUD (status, torch, flip camera, settings), lens pills,
/// and one-tap QR scanner to stream to a PC.
class PhoneCameraView extends StatelessWidget {
  const PhoneCameraView({super.key, required this.controller});

  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final hasCamera = c.textureId != null;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Full-bleed live camera preview or permission / loading gate
          if (hasCamera)
            _LivePhonePreview(controller: c)
          else
            _PhonePermissionGate(controller: c),

          // 2. Optional rule-of-thirds grid
          if (hasCamera && c.showGrid) const _PhoneGridOverlay(),

          // 3. QR scanner reticle when scanning
          if (hasCamera && c.scanningQr)
            _PhoneQrOverlay(onCancel: c.toggleQrScan),

          // 4. Top compact HUD (status pill + torch + flip + settings)
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Align(
                alignment: Alignment.topCenter,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: _StatusPill(controller: c),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (hasCamera) ...[
                          _HudCircleButton(
                            icon: c.camera.torch
                                ? Icons.flashlight_on_rounded
                                : Icons.flashlight_off_rounded,
                            tooltip: c.camera.torch ? 'Torch Off' : 'Torch On',
                            active: c.camera.torch,
                            onTap: c.toggleTorch,
                          ),
                          const SizedBox(width: 8),
                          _HudCircleButton(
                            icon: Icons.cameraswitch_rounded,
                            tooltip: 'Switch Front / Back Camera',
                            onTap: c.flipCamera,
                          ),
                          const SizedBox(width: 8),
                        ],
                        _HudCircleButton(
                          icon: Icons.tune_rounded,
                          tooltip: 'Camera & Connection Settings',
                          onTap: () => _openSettingsSheet(context, c),
                        ),
                      ],
                    ),
                    if (c.statusMessage.isNotEmpty && hasCamera) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                              color: Colors.white.withValues(alpha: 0.14)),
                        ),
                        child: Text(
                          c.statusMessage,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            color: StudioTheme.gray900,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),

          // 5. Bottom floating controls (lens pills + primary Scan / Disconnect CTA)
          if (hasCamera)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (c.telemetry.lenses.length > 1) ...[
                        _LensStrip(controller: c),
                        const SizedBox(height: 14),
                      ],
                      _PrimaryPhoneActionBar(controller: c),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _openSettingsSheet(BuildContext context, StudioController c) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: StudioTheme.gray100,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => ListenableBuilder(
        listenable: c,
        builder: (ctx, _) => DraggableScrollableSheet(
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.9,
          expand: false,
          builder: (ctx, scrollCtrl) => _PhoneSettingsSheet(
            controller: c,
            scrollController: scrollCtrl,
          ),
        ),
      ),
    );
  }
}

/// Properly rotated, full-bleed Camera2 external texture preview.
class _LivePhonePreview extends StatelessWidget {
  const _LivePhonePreview({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final texId = c.textureId!;
    final isPortrait =
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final isFront = c.activeFacing == 'front';

    // Camera2 sensor outputs landscape buffers (previewWidth x previewHeight).
    // In portrait, rotate by sensorOrientation (typically 90° back / 270° front).
    final int quarterTurns;
    if (isPortrait) {
      quarterTurns = (c.sensorOrientation ~/ 90) % 4;
    } else {
      quarterTurns = 0;
    }

    Widget preview = SizedBox(
      width: c.previewWidth.toDouble(),
      height: c.previewHeight.toDouble(),
      child: Texture(
        textureId: texId,
        filterQuality: FilterQuality.medium,
      ),
    );

    if (quarterTurns != 0) {
      preview = RotatedBox(quarterTurns: quarterTurns, child: preview);
    }

    if (isFront) {
      preview = Transform(
        alignment: Alignment.center,
        transform: Matrix4.diagonal3Values(-1.0, 1.0, 1.0),
        child: preview,
      );
    }

    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        alignment: Alignment.center,
        child: preview,
      ),
    );
  }
}

/// Clean mobile-native permission & startup screen (never shows PC onboarding).
class _PhonePermissionGate extends StatelessWidget {
  const _PhonePermissionGate({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final starting = c.cameraStarting && !c.cameraPermissionDenied;

    return Container(
      color: StudioTheme.gray50,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      alignment: Alignment.center,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: StudioTheme.gray200,
                shape: BoxShape.circle,
                border: Border.all(color: StudioTheme.borderControl),
              ),
              alignment: Alignment.center,
              child: const SpectrumIcon(
                SpectrumGlyph.camera,
                size: 30,
                color: StudioTheme.gray900,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              starting
                  ? 'Starting Camera…'
                  : (c.cameraPermissionPermanent
                      ? 'Camera Permission Blocked'
                      : 'Camera Access Needed'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: StudioTheme.gray900,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              starting
                  ? 'Allow camera access when prompted so OpenCam can stream video and scan your PC\'s QR code.'
                  : (c.cameraPermissionPermanent
                      ? 'Open Android App Settings, enable Camera permission for OpenCam, then come back.'
                      : 'OpenCam needs your phone\'s camera to preview video, scan your PC\'s QR code, and stream over Wi-Fi or USB.'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: StudioTheme.gray700,
                height: 1.45,
              ),
            ),
            if (c.statusMessage.isNotEmpty && !starting) ...[
              const SizedBox(height: 12),
              Text(
                c.statusMessage,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  color: StudioTheme.notice,
                ),
              ),
            ],
            const SizedBox(height: 24),
            if (starting)
              const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: StudioTheme.blueAccentHover,
                ),
              )
            else ...[
              SpectrumPillButton(
                label: c.cameraPermissionPermanent
                    ? 'Open App Settings'
                    : 'Allow Camera Access',
                glyph: SpectrumGlyph.camera,
                primary: true,
                expanded: true,
                onTap: c.cameraPermissionPermanent
                    ? c.openAppSettings
                    : c.requestCameraPermission,
              ),
              if (c.cameraPermissionPermanent) ...[
                const SizedBox(height: 10),
                SpectrumPillButton(
                  label: 'Retry Camera',
                  glyph: SpectrumGlyph.reset,
                  expanded: true,
                  onTap: c.requestCameraPermission,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final t = c.telemetry;
    final live = t.connected;
    final res = '${c.previewWidth}×${c.previewHeight}';
    final fpsText = t.fps > 0.5 ? ' · ${t.fps.round()} fps' : '';
    final label = live
        ? 'LIVE · $res$fpsText'
        : (c.scanningQr ? 'Scanning PC QR…' : 'Ready · $res');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: live
              ? StudioTheme.positiveBright.withValues(alpha: 0.7)
              : Colors.white.withValues(alpha: 0.16),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: live
                  ? StudioTheme.positiveBright
                  : (c.scanningQr
                      ? StudioTheme.blueAccentHover
                      : StudioTheme.notice),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: StudioTheme.gray900,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HudCircleButton extends StatelessWidget {
  const _HudCircleButton({
    required this.icon,
    required this.tooltip,
    this.active = false,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active
            ? StudioTheme.blueAccent
            : Colors.black.withValues(alpha: 0.62),
        shape: CircleBorder(
          side: BorderSide(
            color: active
                ? StudioTheme.blueAccentHover
                : Colors.white.withValues(alpha: 0.16),
          ),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: Icon(
                icon,
                size: 19,
                color: StudioTheme.gray900,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LensStrip extends StatelessWidget {
  const _LensStrip({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final lenses = c.telemetry.lenses;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: lenses.map((lens) {
            final selected = lens.id == c.camera.lensId;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => c.updateCamera(c.camera.copyWith(lensId: lens.id)),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: selected
                        ? StudioTheme.blueAccent
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    lens.label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w500,
                      color: StudioTheme.gray900,
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _PrimaryPhoneActionBar extends StatelessWidget {
  const _PrimaryPhoneActionBar({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final live = c.telemetry.connected;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (live)
          _BigFloatingPill(
            glyph: SpectrumGlyph.stop,
            label: 'Disconnect',
            color: StudioTheme.negative,
            onTap: c.disconnectPhoneStream,
          )
        else
          _BigFloatingPill(
            glyph: SpectrumGlyph.qrScan,
            label: c.scanningQr ? 'Stop Scanning' : 'Scan PC QR Code',
            color: c.scanningQr
                ? StudioTheme.gray300
                : StudioTheme.blueAccent,
            onTap: c.toggleQrScan,
          ),
      ],
    );
  }
}

class _BigFloatingPill extends StatelessWidget {
  const _BigFloatingPill({
    required this.glyph,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final SpectrumGlyph glyph;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(28),
      elevation: 4,
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SpectrumIcon(glyph, size: 18, color: StudioTheme.gray900),
              const SizedBox(width: 9),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: StudioTheme.gray900,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhoneQrOverlay extends StatelessWidget {
  const _PhoneQrOverlay({required this.onCancel});
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final size = math.min(MediaQuery.sizeOf(context).width * 0.68, 260.0);
    return IgnorePointer(
      ignoring: true,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: StudioTheme.blueAccentHover,
                  width: 3,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
              ),
              child: const Text(
                'Point at the QR code in OpenCam on your PC',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: StudioTheme.gray900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhoneGridOverlay extends StatelessWidget {
  const _PhoneGridOverlay();

  @override
  Widget build(BuildContext context) =>
      IgnorePointer(child: CustomPaint(painter: _PhoneGridPainter()));
}

class _PhoneGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..strokeWidth = 1;
    for (final f in const [1 / 3, 2 / 3]) {
      canvas.drawLine(
          Offset(size.width * f, 0), Offset(size.width * f, size.height), paint);
      canvas.drawLine(
          Offset(0, size.height * f), Offset(size.width, size.height * f), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PhoneSettingsSheet extends StatefulWidget {
  const _PhoneSettingsSheet({
    required this.controller,
    required this.scrollController,
  });

  final StudioController controller;
  final ScrollController scrollController;

  @override
  State<_PhoneSettingsSheet> createState() => _PhoneSettingsSheetState();
}

class _PhoneSettingsSheetState extends State<_PhoneSettingsSheet> {
  final _uriCtrl = TextEditingController();

  @override
  void dispose() {
    _uriCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final cam = c.camera;

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      children: [
        Center(
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: StudioTheme.gray400,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Camera & Connection',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: StudioTheme.gray900,
          ),
        ),
        const SizedBox(height: 16),

        // Resolution presets
        const Text(
          'Resolution',
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: StudioTheme.gray700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _SheetChip(
              label: '720p',
              selected: !cam.fullSensor && cam.width == 1280 && cam.height == 720,
              onTap: () => c.applyCustomResolution(1280, 720),
            ),
            _SheetChip(
              label: '1080p HD',
              selected: !cam.fullSensor && cam.width == 1920 && cam.height == 1080,
              onTap: () => c.applyCustomResolution(1920, 1080),
            ),
            _SheetChip(
              label: '4K Ultra',
              selected: !cam.fullSensor && cam.width == 3840 && cam.height == 2160,
              onTap: () => c.applyCustomResolution(3840, 2160),
            ),
            _SheetChip(
              label: 'Full Sensor',
              selected: cam.fullSensor,
              onTap: () => c.setFullSensor(!cam.fullSensor),
            ),
          ],
        ),

        const SizedBox(height: 16),
        const Text(
          'Frame Rate & Codec',
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: StudioTheme.gray700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final fps in const [30, 60])
              _SheetChip(
                label: '$fps fps',
                selected: cam.fps == fps,
                onTap: () => c.updateCamera(cam.copyWith(fps: fps)),
              ),
            for (final codec in const ['hevc', 'h264', 'av1'])
              _SheetChip(
                label: codec.toUpperCase(),
                selected: cam.codec.toLowerCase() == codec,
                onTap: () => c.updateCamera(cam.copyWith(codec: codec)),
              ),
          ],
        ),

        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: SpectrumPillButton(
                label: c.showGrid ? 'Hide Grid' : 'Show Grid',
                glyph: SpectrumGlyph.grid,
                primary: c.showGrid,
                expanded: true,
                onTap: c.toggleGrid,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SpectrumPillButton(
                label: cam.torch ? 'Torch On' : 'Torch Off',
                glyph: SpectrumGlyph.looks,
                primary: cam.torch,
                expanded: true,
                onTap: c.toggleTorch,
              ),
            ),
          ],
        ),

        const SizedBox(height: 20),
        const Divider(height: 1, color: StudioTheme.borderSubtle),
        const SizedBox(height: 16),
        const Text(
          'Manual PC Pairing Link',
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: StudioTheme.gray700),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _uriCtrl,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'opencam2://...',
                  isDense: true,
                  filled: true,
                  fillColor: StudioTheme.gray200,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide:
                        const BorderSide(color: StudioTheme.borderControl),
                  ),
                ),
                onSubmitted: (v) {
                  c.streamToPcUri(v.trim());
                  Navigator.of(context).pop();
                },
              ),
            ),
            const SizedBox(width: 8),
            SpectrumPillButton(
              label: 'Connect',
              primary: true,
              onTap: () {
                c.streamToPcUri(_uriCtrl.text.trim());
                Navigator.of(context).pop();
              },
            ),
          ],
        ),

        if (c.pairingUri.isNotEmpty) ...[
          const SizedBox(height: 20),
          const Divider(height: 1, color: StudioTheme.borderSubtle),
          const SizedBox(height: 16),
          const Text(
            'Phone Host Link (for USB / manual connect from PC)',
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: StudioTheme.gray700),
          ),
          const SizedBox(height: 10),
          Center(
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: QrImageView(data: c.pairingUri, size: 136),
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: SpectrumPillButton(
              label: 'Copy Phone Link',
              glyph: SpectrumGlyph.copy,
              onTap: () =>
                  Clipboard.setData(ClipboardData(text: c.pairingUri)),
            ),
          ),
        ],
      ],
    );
  }
}

class _SheetChip extends StatelessWidget {
  const _SheetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? StudioTheme.blueAccent : StudioTheme.gray200,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected
                ? StudioTheme.blueAccentHover
                : StudioTheme.borderControl,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: StudioTheme.gray900,
          ),
        ),
      ),
    );
  }
}
