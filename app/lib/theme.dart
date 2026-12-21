import 'package:material_ui/material_ui.dart';

/// 1:1 Adobe Spectrum 2 (Darkest) design token system.
/// Pure neutral gray elevation ramp + Spectrum Accent Blue (#2680EB / #378EF0)
/// + hairline structural borders and precision studio typography.
abstract final class StudioTheme {
  // Adobe Spectrum 2 Darkest neutral gray ramp
  static const Color gray50 = Color(0xFF111111); // Viewport canvas
  static const Color gray75 = Color(0xFF1B1B1B); // Header & vertical tool rail
  static const Color gray100 = Color(0xFF222222); // Inspector surface & cards
  static const Color gray200 = Color(0xFF2C2C2C); // Control wells / hover
  static const Color gray300 = Color(0xFF393939); // Input fill / selected well
  static const Color gray400 = Color(0xFF494949); // Strong control borders
  static const Color gray500 = Color(0xFF5D5D5D); // Slider tracks / disabled
  static const Color gray600 = Color(0xFF838383); // Muted metadata / hints
  static const Color gray700 = Color(0xFFB3B3B3); // Secondary text & icons
  static const Color gray800 = Color(0xFFEBEBEB); // Primary text & active icons
  static const Color gray900 = Color(0xFFFFFFFF); // High-emphasis ink

  // Structural hairline dividers
  static const Color borderSubtle = Color(0xFF323232);
  static const Color borderControl = Color(0xFF4B4B4B);

  // Adobe Spectrum 2 semantic colors
  static const Color blueAccent = Color(0xFF2680EB);
  static const Color blueAccentHover = Color(0xFF378EF0);
  static const Color blueAccentSoft = Color(0x29378EF0);
  static const Color positive = Color(0xFF2D9D78);
  static const Color positiveBright = Color(0xFF33AB84);
  static const Color positiveSoft = Color(0x262D9D78);
  static const Color notice = Color(0xFFE68619);
  static const Color negative = Color(0xFFE34850);

  // Backwards-compatible aliases
  static const Color plane0Canvas = gray50;
  static const Color plane1Rail = gray75;
  static const Color plane2Panel = gray100;
  static const Color plane3Control = gray200;
  static const Color borderStrong = borderControl;
  static const Color accent = blueAccentHover;
  static const Color accentSoft = blueAccentSoft;
  static const Color textPrimary = gray800;
  static const Color textSecondary = gray700;
  static const Color textMuted = gray600;
  static const Color warn = notice;
  static const Color danger = negative;

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: blueAccent,
      onPrimary: gray900,
      secondary: blueAccentHover,
      surface: gray100,
      onSurface: gray800,
      error: negative,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: gray50,
      canvasColor: gray100,
      dividerColor: borderSubtle,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: const Color(0x14FFFFFF),
      textTheme: const TextTheme(
        titleMedium: TextStyle(
          color: gray800,
          fontSize: 14,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.15,
        ),
        bodyMedium: TextStyle(color: gray800, fontSize: 13),
        bodySmall: TextStyle(color: gray700, fontSize: 12),
        labelMedium: TextStyle(
          color: gray700,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: gray300,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: borderControl),
        ),
        textStyle: const TextStyle(color: gray900, fontSize: 11.5),
      ),
      sliderTheme: const SliderThemeData(
        trackHeight: 2.0,
        activeTrackColor: gray800,
        inactiveTrackColor: gray400,
        thumbColor: gray100,
        overlayColor: blueAccentSoft,
        overlayShape: RoundSliderOverlayShape(overlayRadius: 11),
        thumbShape: _SpectrumSliderThumbShape(),
        trackShape: RectangularSliderTrackShape(),
      ),
    );
  }
}

/// Authentic Adobe Spectrum 2 hollow-ring slider handle (14px outer, 2px crisp ring).
class _SpectrumSliderThumbShape extends SliderComponentShape {
  const _SpectrumSliderThumbShape();

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(14, 14);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final active = activationAnimation.value > 0.1;
    final fillPaint = Paint()
      ..color = StudioTheme.gray100
      ..style = PaintingStyle.fill;
    final ringPaint = Paint()
      ..color = active ? StudioTheme.blueAccentHover : StudioTheme.gray800
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    canvas.drawCircle(center, 6.0, fillPaint);
    canvas.drawCircle(center, 6.0, ringPaint);
  }
}
