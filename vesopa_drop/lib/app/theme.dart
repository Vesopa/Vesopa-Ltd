import 'package:flutter/material.dart';

/// Vesopa Drop's look (owner approved, 2026-12-20): black and white surfaces
/// with Vesopa Lime, the green of the real Vesopa logo (`logo.svg`, #A5C715).
abstract final class Drop {
  static const lime = Color(0xFFA5C715);
  static const limeHi = Color(0xFFBFE021);
  static const limeInk = Color(0xFF4A5A08);
  static const ink = Color(0xFF0B0B0A);
  static const card = Color(0xFF171715);
  static const line = Color(0x14FFFFFF);
  static const paper = Color(0xFFF6F6F3);
  static const white = Color(0xFFF5F5F2);
  static const soft = Color(0xFFA3A39C);
  static const softer = Color(0xFFC9C9C2);
  static const mark = Color(0xFF1D1D1B);

  /// Space Grotesk is one variable font, so its weight is a variation.
  static TextStyle display(double size, {double weight = 700, Color color = white, double? height}) => TextStyle(
    fontFamily: 'SpaceGrotesk',
    fontSize: size,
    fontWeight: weight >= 600 ? FontWeight.w700 : FontWeight.w500,
    fontVariations: [FontVariation('wght', weight)],
    letterSpacing: size >= 24 ? -0.02 * size : 0,
    height: height,
    color: color,
  );
}

ThemeData dropTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: Drop.ink,
    fontFamily: 'Inter',
    colorScheme: const ColorScheme.dark(
      primary: Drop.lime,
      onPrimary: Drop.ink,
      secondary: Drop.lime,
      surface: Drop.ink,
      onSurface: Drop.white,
    ),
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: Drop.white, displayColor: Drop.white, fontFamily: 'Inter'),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Drop.white,
      contentTextStyle: TextStyle(color: Drop.ink, fontFamily: 'Inter', fontWeight: FontWeight.w600),
    ),
  );
}
