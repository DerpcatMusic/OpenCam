import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../controller.dart';
import '../theme.dart';
import 'spectrum_icons.dart';
import 'studio_dock.dart';

/// Main studio canvas (Adobe Spectrum 2 Gray 50 viewport):
/// displays live zero-copy GPU camera feed with Impeller shader when connected,
/// or a clean Spectrum 2 QR onboarding card when waiting for a phone.
class StudioViewfinder extends StatefulWidget {
  const StudioViewfinder({super.key, required this.controller});

  final StudioController controller;

  @override
  State<StudioViewfinder> createState() => _StudioViewfinderState();
}

class _StudioViewfinderState extends State<StudioViewfinder> {
  ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _loadShader();
  }

  Future<void> _loadShader() async {
    try {
      final program =
          await ui.FragmentProgram.fromAsset('shaders/opencam_preview.frag');
      if (!mounted) return;
      setState(() {
        _program = program;
        _shader = program.fragmentShader();
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    if (!c.hasLiveVideo) {
      return _QrOnboardingStage(controller: c);
    }

    final texId = c.textureId!;
    final w = c.telemetry.width > 0 ? c.telemetry.width.toDouble() : 16.0;
    final h = c.telemetry.height > 0 ? c.telemetry.height.toDouble() : 9.0;

    return Container(
      color: StudioTheme.gray50,
      padding: const EdgeInsets.all(20),
      alignment: Alignment.center,
      child: AspectRatio(
        aspectRatio: w / h,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: c.telemetry.vcamActive
                  ? StudioTheme.positiveBright
                  : StudioTheme.borderSubtle,
              width: c.telemetry.vcamActive ? 1.5 : 1.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildShadedTexture(texId, c),
              if (c.scanningQr) const _QrReticleOverlay(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildShadedTexture(int textureId, StudioController c) {
    final raw = Texture(
      textureId: textureId,
      filterQuality: FilterQuality.medium,
    );
    final shader = _shader;
    if (shader == null ||
        _program == null ||
        !ui.ImageFilter.isShaderFilterSupported) {
      return Stack(
        fit: StackFit.expand,
        children: [
          raw,
          if (c.showGrid) const _FallbackGridOverlay(),
        ],
      );
    }

    shader
      ..setFloat(2, c.showGrid ? 1.0 : 0.0)
      ..setFloat(3, 0.0)
      ..setFloat(4, c.telemetry.vcamActive ? 1.0 : 0.0);

    return ImageFiltered(
      imageFilter: ui.ImageFilter.shader(shader),
      child: raw,
    );
  }
}

/// Clean Adobe Spectrum 2 onboarding dialog card with front-and-center QR code.
class _QrOnboardingStage extends StatelessWidget {
  const _QrOnboardingStage({required this.controller});
  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Container(
      color: StudioTheme.gray50,
      alignment: Alignment.center,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Container(
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: StudioTheme.gray100,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: StudioTheme.borderSubtle),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 480;
                final qrColumn = Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: QrImageView(
                        data: c.pairingUri.isNotEmpty
                            ? c.pairingUri
                            : 'opencam2://127.0.0.1:4938',
                        size: 180,
                        backgroundColor: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (c.env.hasWifi)
                          const _SpectrumBadge('Wi-Fi Ready', positive: true),
                        if (c.env.hasWifi && c.env.hasTailscale)
                          const SizedBox(width: 6),
                        if (c.env.hasTailscale)
                          const _SpectrumBadge('Tailscale', positive: false),
                      ],
                    ),
                  ],
                );

                final guideColumn = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Connect Your Phone',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: StudioTheme.gray900,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Direct encrypted video over Wi-Fi, USB, or Tailscale. No account, no cloud, no IP typing.',
                      style: TextStyle(
                        fontSize: 13,
                        color: StudioTheme.gray700,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 18),
                    const _StepRow('1', 'Open OpenCam on your phone'),
                    const SizedBox(height: 10),
                    const _StepRow(
                        '2', 'Tap "Scan PC Code" and point at this QR'),
                    const SizedBox(height: 10),
                    const _StepRow('3',
                        'Choose "OpenCam" in OBS, Zoom, Discord, or browser'),
                    const SizedBox(height: 22),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (c.env.usbPhone.isNotEmpty)
                          SpectrumPillButton(
                            label: 'Connect ${c.env.usbPhone} (USB)',
                            glyph: SpectrumGlyph.usb,
                            primary: true,
                            onTap: c.connectUsb,
                          ),
                        SpectrumPillButton(
                          label: 'Try Test Camera & Shaders',
                          glyph: SpectrumGlyph.play,
                          primary: c.env.usbPhone.isEmpty,
                          onTap: c.toggleStudioDemo,
                        ),
                        if (c.pairingUri.isNotEmpty)
                          SpectrumPillButton(
                            label: 'Copy Link',
                            glyph: SpectrumGlyph.copy,
                            onTap: () => Clipboard.setData(
                              ClipboardData(text: c.pairingUri),
                            ),
                          ),
                      ],
                    ),
                  ],
                );

                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      qrColumn,
                      const SizedBox(width: 28),
                      Expanded(child: guideColumn),
                    ],
                  );
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [qrColumn, const SizedBox(height: 20), guideColumn],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow(this.numText, this.text);
  final String numText;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: StudioTheme.gray200,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: StudioTheme.borderControl),
          ),
          child: Text(
            numText,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: StudioTheme.gray900,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              text,
              style: const TextStyle(
                  fontSize: 13, color: StudioTheme.gray800, height: 1.35),
            ),
          ),
        ),
      ],
    );
  }
}

class _SpectrumBadge extends StatelessWidget {
  const _SpectrumBadge(this.label, {required this.positive});
  final String label;
  final bool positive;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: positive ? StudioTheme.positive : StudioTheme.blueAccent,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: StudioTheme.gray900,
        ),
      ),
    );
  }
}

class _QrReticleOverlay extends StatelessWidget {
  const _QrReticleOverlay();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: Container(
          width: 220,
          height: 220,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: StudioTheme.blueAccentHover, width: 2),
          ),
          alignment: Alignment.bottomCenter,
          padding: const EdgeInsets.only(bottom: 12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: StudioTheme.gray75.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: StudioTheme.borderControl),
            ),
            child: const Text(
              'Point at PC QR Code',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }
}

class _FallbackGridOverlay extends StatelessWidget {
  const _FallbackGridOverlay();

  @override
  Widget build(BuildContext context) =>
      IgnorePointer(child: CustomPaint(painter: _GridPainter()));
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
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
