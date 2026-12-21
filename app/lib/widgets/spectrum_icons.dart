import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Hand-crafted geometric stroke icons modeled 1:1 on Adobe Spectrum 2 iconography
/// (18×18 viewbox, crisp 1.5px strokes, rounded joins, zero chunky Material bloat).
enum SpectrumGlyph {
  aperture,
  qrCode,
  qrScan,
  looks,
  camera,
  scopes,
  broadcast,
  usb,
  laptop,
  phone,
  copy,
  reset,
  chevronLeft,
  chevronRight,
  play,
  stop,
  check,
  info,
  grid,
}

class SpectrumIcon extends StatelessWidget {
  const SpectrumIcon(
    this.glyph, {
    super.key,
    this.size = 18,
    this.color = const Color(0xFFEBEBEB),
    this.strokeWidth = 1.5,
  });

  final SpectrumGlyph glyph;
  final double size;
  final Color color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _SpectrumIconPainter(glyph, color, strokeWidth),
      ),
    );
  }
}

class _SpectrumIconPainter extends CustomPainter {
  const _SpectrumIconPainter(this.glyph, this.color, this.strokeWidth);

  final SpectrumGlyph glyph;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 18.0;
    canvas.save();
    canvas.scale(s, s);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    switch (glyph) {
      case SpectrumGlyph.aperture:
        canvas.drawCircle(const Offset(9, 9), 7.2, stroke);
        canvas.drawCircle(const Offset(9, 9), 2.4, stroke);
        for (var i = 0; i < 6; i++) {
          final a = i * math.pi / 3;
          final p1 = Offset(9 + math.cos(a) * 2.4, 9 + math.sin(a) * 2.4);
          final p2 = Offset(9 + math.cos(a + 0.65) * 7.0,
              9 + math.sin(a + 0.65) * 7.0);
          canvas.drawLine(p1, p2, stroke);
        }

      case SpectrumGlyph.qrCode:
        // Three crisp finder squares + lower-right data modules
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                const Rect.fromLTWH(2.2, 2.2, 5.2, 5.2), const Radius.circular(1)),
            stroke);
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                const Rect.fromLTWH(10.6, 2.2, 5.2, 5.2), const Radius.circular(1)),
            stroke);
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                const Rect.fromLTWH(2.2, 10.6, 5.2, 5.2), const Radius.circular(1)),
            stroke);
        canvas.drawRect(const Rect.fromLTWH(4.1, 4.1, 1.4, 1.4), fill);
        canvas.drawRect(const Rect.fromLTWH(12.5, 4.1, 1.4, 1.4), fill);
        canvas.drawRect(const Rect.fromLTWH(4.1, 12.5, 1.4, 1.4), fill);
        canvas.drawRect(const Rect.fromLTWH(10.6, 10.6, 1.8, 1.8), fill);
        canvas.drawRect(const Rect.fromLTWH(14.0, 10.6, 1.8, 1.8), fill);
        canvas.drawRect(const Rect.fromLTWH(12.3, 12.3, 1.8, 1.8), fill);
        canvas.drawRect(const Rect.fromLTWH(10.6, 14.0, 1.8, 1.8), fill);
        canvas.drawRect(const Rect.fromLTWH(14.0, 14.0, 1.8, 1.8), fill);

      case SpectrumGlyph.qrScan:
        final p = Path()
          ..moveTo(2.5, 6)
          ..lineTo(2.5, 3.5)
          ..quadraticBezierTo(2.5, 2.5, 3.5, 2.5)
          ..lineTo(6, 2.5)
          ..moveTo(12, 2.5)
          ..lineTo(14.5, 2.5)
          ..quadraticBezierTo(15.5, 2.5, 15.5, 3.5)
          ..lineTo(15.5, 6)
          ..moveTo(15.5, 12)
          ..lineTo(15.5, 14.5)
          ..quadraticBezierTo(15.5, 15.5, 14.5, 15.5)
          ..lineTo(12, 15.5)
          ..moveTo(6, 15.5)
          ..lineTo(3.5, 15.5)
          ..quadraticBezierTo(2.5, 15.5, 2.5, 14.5)
          ..lineTo(2.5, 12);
        canvas.drawPath(p, stroke);
        canvas.drawLine(const Offset(4.2, 9), const Offset(13.8, 9), stroke);

      case SpectrumGlyph.looks:
        // Adobe Lightroom/Spectrum three precision adjustment sliders
        canvas.drawLine(const Offset(2.5, 4.5), const Offset(15.5, 4.5), stroke);
        canvas.drawLine(const Offset(2.5, 9.0), const Offset(15.5, 9.0), stroke);
        canvas.drawLine(const Offset(2.5, 13.5), const Offset(15.5, 13.5), stroke);
        canvas.drawCircle(const Offset(6.5, 4.5), 1.8, fill);
        canvas.drawCircle(const Offset(11.8, 9.0), 1.8, fill);
        canvas.drawCircle(const Offset(7.8, 13.5), 1.8, fill);

      case SpectrumGlyph.camera:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(2.0, 4.8, 14.0, 9.8),
            const Radius.circular(2.0),
          ),
          stroke,
        );
        final top = Path()
          ..moveTo(6.0, 4.8)
          ..lineTo(7.2, 2.8)
          ..lineTo(10.8, 2.8)
          ..lineTo(12.0, 4.8);
        canvas.drawPath(top, stroke);
        canvas.drawCircle(const Offset(9.0, 9.7), 2.7, stroke);

      case SpectrumGlyph.scopes:
        // Clean viewfinder frame with waveform trace inside
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(2.0, 3.0, 14.0, 12.0),
            const Radius.circular(1.8),
          ),
          stroke,
        );
        final wave = Path()
          ..moveTo(3.8, 10.5)
          ..lineTo(6.0, 10.5)
          ..lineTo(7.4, 6.2)
          ..lineTo(9.4, 12.0)
          ..lineTo(11.2, 8.2)
          ..lineTo(12.6, 10.5)
          ..lineTo(14.2, 10.5);
        canvas.drawPath(wave, stroke);

      case SpectrumGlyph.broadcast:
        // Spectrum live output / virtual camera beacon
        canvas.drawCircle(const Offset(9, 9), 2.0, fill);
        canvas.drawArc(
            Rect.fromCircle(center: const Offset(9, 9), radius: 4.7),
            -math.pi * 0.35,
            math.pi * 0.7,
            false,
            stroke);
        canvas.drawArc(
            Rect.fromCircle(center: const Offset(9, 9), radius: 4.7),
            math.pi * 0.65,
            math.pi * 0.7,
            false,
            stroke);
        canvas.drawArc(
            Rect.fromCircle(center: const Offset(9, 9), radius: 7.4),
            -math.pi * 0.38,
            math.pi * 0.76,
            false,
            stroke);
        canvas.drawArc(
            Rect.fromCircle(center: const Offset(9, 9), radius: 7.4),
            math.pi * 0.62,
            math.pi * 0.76,
            false,
            stroke);

      case SpectrumGlyph.usb:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(5.6, 2.2, 6.8, 4.4),
            const Radius.circular(0.8),
          ),
          stroke,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(4.4, 6.6, 9.2, 5.2),
            const Radius.circular(1.4),
          ),
          stroke,
        );
        canvas.drawLine(const Offset(9.0, 11.8), const Offset(9.0, 16.0), stroke);
        canvas.drawCircle(const Offset(7.7, 4.4), 0.65, fill);
        canvas.drawCircle(const Offset(10.3, 4.4), 0.65, fill);

      case SpectrumGlyph.laptop:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(3.0, 3.6, 12.0, 8.2),
            const Radius.circular(1.3),
          ),
          stroke,
        );
        canvas.drawLine(const Offset(1.6, 14.0), const Offset(16.4, 14.0), stroke);

      case SpectrumGlyph.phone:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(5.0, 2.0, 8.0, 14.0),
            const Radius.circular(1.8),
          ),
          stroke,
        );
        canvas.drawLine(const Offset(7.8, 13.8), const Offset(10.2, 13.8), stroke);

      case SpectrumGlyph.copy:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(6.2, 6.2, 9.2, 9.2),
            const Radius.circular(1.5),
          ),
          stroke,
        );
        final back = Path()
          ..moveTo(4.6, 11.8)
          ..lineTo(3.8, 11.8)
          ..quadraticBezierTo(2.6, 11.8, 2.6, 10.6)
          ..lineTo(2.6, 3.8)
          ..quadraticBezierTo(2.6, 2.6, 3.8, 2.6)
          ..lineTo(10.6, 2.6)
          ..quadraticBezierTo(11.8, 2.6, 11.8, 3.8)
          ..lineTo(11.8, 4.6);
        canvas.drawPath(back, stroke);

      case SpectrumGlyph.reset:
        canvas.drawArc(
          Rect.fromCircle(center: const Offset(9, 9), radius: 5.5),
          -math.pi * 0.72,
          math.pi * 1.55,
          false,
          stroke,
        );
        final arrow = Path()
          ..moveTo(3.2, 4.2)
          ..lineTo(4.2, 7.2)
          ..lineTo(7.2, 6.2);
        canvas.drawPath(arrow, stroke);

      case SpectrumGlyph.chevronLeft:
        final p = Path()
          ..moveTo(11.2, 4.2)
          ..lineTo(6.4, 9.0)
          ..lineTo(11.2, 13.8);
        canvas.drawPath(p, stroke);

      case SpectrumGlyph.chevronRight:
        final p = Path()
          ..moveTo(6.8, 4.2)
          ..lineTo(11.6, 9.0)
          ..lineTo(6.8, 13.8);
        canvas.drawPath(p, stroke);

      case SpectrumGlyph.play:
        final p = Path()
          ..moveTo(5.2, 3.6)
          ..lineTo(14.2, 9.0)
          ..lineTo(5.2, 14.4)
          ..close();
        canvas.drawPath(p, stroke);

      case SpectrumGlyph.stop:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(4.2, 4.2, 9.6, 9.6),
            const Radius.circular(1.5),
          ),
          stroke,
        );

      case SpectrumGlyph.check:
        final p = Path()
          ..moveTo(3.6, 9.4)
          ..lineTo(7.4, 13.2)
          ..lineTo(14.6, 5.2);
        canvas.drawPath(p, stroke);

      case SpectrumGlyph.info:
        canvas.drawCircle(const Offset(9, 9), 6.8, stroke);
        canvas.drawLine(const Offset(9, 8.2), const Offset(9, 12.6), stroke);
        canvas.drawCircle(const Offset(9, 5.7), 0.75, fill);

      case SpectrumGlyph.grid:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(2.4, 2.4, 13.2, 13.2),
            const Radius.circular(1.5),
          ),
          stroke,
        );
        canvas.drawLine(const Offset(6.8, 2.4), const Offset(6.8, 15.6), stroke);
        canvas.drawLine(const Offset(11.2, 2.4), const Offset(11.2, 15.6), stroke);
        canvas.drawLine(const Offset(2.4, 6.8), const Offset(15.6, 6.8), stroke);
        canvas.drawLine(const Offset(2.4, 11.2), const Offset(15.6, 11.2), stroke);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SpectrumIconPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}
