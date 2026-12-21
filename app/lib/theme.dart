import 'package:material_ui/material_ui.dart';

/// Calm, achromatic dark studio theme: zero visual noise, crisp hierarchy, emerald-mint live cue.
abstract final class StudioTheme {
  static const canvas = Color(0xFF09090B);
  static const glass = Color(0xCC131317);
  static const surface = Color(0xFF19191F);
  static const border = Color(0x1FFFFFFF);
  static const textPrimary = Color(0xFFF4F4F7);
  static const textMuted = Color(0xFF9A9AA6);
  static const accent = Color(0xFF4CE0B3);
  static const danger = Color(0xFFFF6B6B);

  static ThemeData dark() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: canvas,
      colorScheme: const ColorScheme.dark(
        surface: surface,
        primary: accent,
        onPrimary: Color(0xFF061A14),
        secondary: Color(0xFF8C94A8),
        error: danger,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: textPrimary,
        inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
        thumbColor: textPrimary,
        overlayColor: textPrimary.withValues(alpha: 0.10),
        trackHeight: 2.5,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
      ),
      textTheme: base.textTheme.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
      ),
    );
  }
}
