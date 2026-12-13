import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// Scrum V Café & Bistro's own look, as on scrumvcafe.site (owner,
/// 2026-12-13): red, black and white, nothing else. Bold red sections, white
/// surfaces, black type, rounded outlined buttons. The site's own type:
/// Oswald for headings, Kaushan Script for the café's signature, Inter for
/// everything you read (all three under the SIL Open Font Licence, in
/// assets/fonts with their licences).
class Brand {
  // The owner's palette, exactly.
  static const red = Color(0xFFF51F35);
  static const black = Color(0xFF111111);
  static const white = Color(0xFFFFFFFF);
  static const soft = Color(0xFFF7F6F4);
  static const grey = Color(0xFF666666);

  // Shades of the same three, for depth (pressed red, hairlines, washes).
  static const redDeep = Color(0xFFC8102A);
  static const redWash = Color(0xFFFFE8EA);
  static const line = Color(0xFFE6E3DF);
  static const ink = Color(0xFF1C1C1C);

  // Meanings, kept inside the palette: no green, no orange.
  static const success = black;
  static const danger = redDeep;

  // Earlier names, now in the brand's colours, so Restaurant mode follows.
  static const cream = white;
  static const latte = red;
  static const crema = red;
  static const paper = soft;

  static const display = 'Oswald';
  static const script = 'Kaushan';
  static const body = 'Inter';

  static const radius = 20.0;

  static List<BoxShadow> get shadow => [
    BoxShadow(color: black.withValues(alpha: 0.07), blurRadius: 18, offset: const Offset(0, 8)),
    BoxShadow(color: black.withValues(alpha: 0.04), blurRadius: 4, offset: const Offset(0, 1)),
  ];
}

/// Oswald capitals, the way the website sets its headings.
TextStyle displayStyle(double size, {Color color = Brand.black, double spacing = 0.4, FontWeight weight = FontWeight.w700}) =>
    TextStyle(fontFamily: Brand.display, fontSize: size, fontWeight: weight, color: color, letterSpacing: spacing, height: 1.1);

ThemeData buildTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.light,
    primary: Brand.red,
    onPrimary: Brand.white,
    primaryContainer: Brand.redWash,
    onPrimaryContainer: Brand.black,
    secondary: Brand.black,
    onSecondary: Brand.white,
    secondaryContainer: Brand.soft,
    onSecondaryContainer: Brand.black,
    tertiary: Brand.black,
    onTertiary: Brand.white,
    error: Brand.danger,
    onError: Brand.white,
    surface: Brand.white,
    onSurface: Brand.black,
    onSurfaceVariant: Brand.grey,
    outline: Brand.line,
    outlineVariant: Brand.line,
    surfaceContainerLowest: Brand.white,
    surfaceContainerLow: Brand.soft,
    surfaceContainer: Brand.soft,
    surfaceContainerHigh: Brand.soft,
    surfaceContainerHighest: Color(0xFFEFEDEA),
    inverseSurface: Brand.black,
    onInverseSurface: Brand.white,
    inversePrimary: Brand.red,
    shadow: Brand.black,
    scrim: Brand.black,
    surfaceTint: Colors.transparent,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: Brand.body);
  final t = base.textTheme;
  final type = t
      .copyWith(
        displaySmall: t.displaySmall?.copyWith(fontFamily: Brand.display, fontWeight: FontWeight.w700),
        headlineLarge: t.headlineLarge?.copyWith(fontFamily: Brand.display, fontWeight: FontWeight.w700),
        headlineMedium: t.headlineMedium?.copyWith(fontFamily: Brand.display, fontWeight: FontWeight.w700),
        headlineSmall: t.headlineSmall?.copyWith(fontFamily: Brand.display, fontWeight: FontWeight.w700),
        titleLarge: t.titleLarge?.copyWith(fontFamily: Brand.display, fontWeight: FontWeight.w700, letterSpacing: 0.3),
      )
      .apply(bodyColor: Brand.black, displayColor: Brand.black);
  const pill = StadiumBorder();
  return base.copyWith(
    textTheme: type,
    scaffoldBackgroundColor: Brand.soft,
    appBarTheme: AppBarTheme(
      backgroundColor: Brand.black,
      foregroundColor: Brand.white,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: displayStyle(21, color: Brand.white, spacing: 0.6),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Brand.red,
        foregroundColor: Brand.white,
        disabledBackgroundColor: const Color(0xFFE2DFDB),
        disabledForegroundColor: Brand.grey,
        minimumSize: const Size(48, 54),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        textStyle: const TextStyle(fontFamily: Brand.body, fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: 0.2),
        shape: pill,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Brand.black,
        minimumSize: const Size(48, 48),
        side: const BorderSide(color: Brand.black, width: 1.6),
        textStyle: const TextStyle(fontFamily: Brand.body, fontSize: 15, fontWeight: FontWeight.w700),
        shape: pill,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Brand.red,
        textStyle: const TextStyle(fontFamily: Brand.body, fontWeight: FontWeight.w700),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Brand.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Brand.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Brand.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Brand.red, width: 2),
      ),
    ),
    cardTheme: CardThemeData(
      color: Brand.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Brand.radius),
        side: const BorderSide(color: Brand.line),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: Brand.white,
      selectedColor: Brand.black,
      side: const BorderSide(color: Brand.line),
      shape: pill,
      labelStyle: const TextStyle(fontFamily: Brand.body, fontWeight: FontWeight.w600, color: Brand.black),
      secondaryLabelStyle: const TextStyle(fontFamily: Brand.body, fontWeight: FontWeight.w600, color: Brand.white),
      checkmarkColor: Brand.white,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Brand.black : Brand.white),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? Brand.grey.withValues(alpha: 0.5)
              : s.contains(WidgetState.selected)
              ? Brand.white
              : Brand.black,
        ),
        side: const WidgetStatePropertyAll(BorderSide(color: Brand.black, width: 1.4)),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: Brand.body, fontWeight: FontWeight.w700)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Brand.white,
      indicatorColor: Brand.redWash,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 68,
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? Brand.red : Brand.black, size: 26)),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontFamily: Brand.body,
          fontSize: 12,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w600,
          color: s.contains(WidgetState.selected) ? Brand.red : Brand.black,
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Brand.white : Brand.grey),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Brand.red : Brand.soft),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Brand.red),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Brand.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    dialogTheme: const DialogThemeData(backgroundColor: Brand.white, surfaceTintColor: Colors.transparent),
    dividerTheme: const DividerThemeData(color: Brand.line, space: 1),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Brand.black,
      contentTextStyle: const TextStyle(fontFamily: Brand.body, color: Brand.white, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: FadeForwardsPageTransitionsBuilder(), TargetPlatform.iOS: CupertinoPageTransitionsBuilder()},
    ),
  );
}
