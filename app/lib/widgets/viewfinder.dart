import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../theme.dart';

/// Full-bleed GPU viewfinder backed by a zero-copy native `Texture` and Impeller fragment shader.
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
    } catch (_) {
      // Fallback gracefully when running headless tests without compiled shader assets.
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final texId = c.textureId;
    final w = c.telemetry.width > 0 ? c.telemetry.width.toDouble() : 16.0;
    final h = c.telemetry.height > 0 ? c.telemetry.height.toDouble() : 9.0;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (c.activeTab != null) {
          c.closePanel();
        }
      },
      onDoubleTap: c.toggleHud,
      child: Container(
        color: StudioTheme.canvas,
        alignment: Alignment.center,
        child: texId == null
            ? _EmptyViewfinder(controller: c)
            : AspectRatio(
                aspectRatio: w / h,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: _buildShadedTexture(texId, c),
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
    if (shader == null || _program == null || !ui.ImageFilter.isShaderFilterSupported) {
      return Stack(
        fit: StackFit.expand,
        children: [
          raw,
          if (c.showGrid) const _FallbackGridOverlay(),
        ],
      );
    }

    // Bind live preview uniforms directly to Impeller's ImageFilter.shader (zero CPU cost).
    // Vignette is already applied in WGSL `grade.wgsl` so keep preview vignette neutral (0.0).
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

class _EmptyViewfinder extends StatelessWidget {
  const _EmptyViewfinder({required this.controller});

  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: StudioTheme.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: StudioTheme.border),
          ),
          child: const Icon(Icons.videocam_outlined,
              size: 28, color: StudioTheme.textMuted),
        ),
        const SizedBox(height: 16),
        const Text(
          'OpenCam Studio',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          controller.statusMessage.isNotEmpty
              ? controller.statusMessage
              : 'Connect a phone over Wi-Fi, Tailscale, or USB',
          style: const TextStyle(fontSize: 13, color: StudioTheme.textMuted),
        ),
      ],
    );
  }
}

class _FallbackGridOverlay extends StatelessWidget {
  const _FallbackGridOverlay();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(painter: _GridPainter()),
    );
  }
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
