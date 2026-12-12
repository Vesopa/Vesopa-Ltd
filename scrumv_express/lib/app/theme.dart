import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// The café's look (owner, 2026-12-12: "Café black + cup style"): the black
/// of the cup and the cream of the latte, as on scrumvcafe.site.
class Brand {
  static const black = Color(0xFF121110);
  static const ink = Color(0xFF1E1C1A);
  static const cream = Color(0xFFF4EBDD);
  static const latte = Color(0xFFC89B6D);
  static const crema = Color(0xFF8A5A33);
  static const paper = Color(0xFFFFFCF7);
  static const success = Color(0xFF2E7D4F);
  static const danger = Color(0xFFB3261E);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: Brand.crema,
    primary: Brand.black,
    onPrimary: Brand.cream,
    secondary: Brand.crema,
    onSecondary: Colors.white,
    surface: Brand.paper,
    error: Brand.danger,
  );
  // The platform's own type (Roboto on Android, San Francisco on iPhone),
  // which button labels also take their font from.
  final type = Typography.material2021(platform: defaultTargetPlatform).black;
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Brand.paper,
    appBarTheme: const AppBarTheme(
      backgroundColor: Brand.black,
      foregroundColor: Brand.cream,
      centerTitle: false,
      elevation: 0,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Brand.black,
        foregroundColor: Brand.cream,
        minimumSize: const Size(48, 52),
        textStyle: type.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Brand.black,
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Brand.black.withValues(alpha: 0.08)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
