import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_tokens.dart';

const kSystemBarStyle = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemStatusBarContrastEnforced: false,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarContrastEnforced: false,
);

/// Keep the system bars stable even on routes without a Material AppBar.
class KMusicSystemBars extends StatelessWidget {
  const KMusicSystemBars({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).platform != TargetPlatform.android) return child;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: kSystemBarStyle,
      child: child,
    );
  }
}

/// Builds Material ThemeData adhering strictly to clean-ui geometric radii,
/// monochrome typography, and 60-30-10 surfaces.
ThemeData buildKazuTheme(KazuPalette p) {
  final brightness = p.isDark ? Brightness.dark : Brightness.light;
  final baseTextTheme = ThemeData(brightness: brightness).textTheme;

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: p.canvas,
    canvasColor: p.canvas,
    dividerColor: p.border,
    splashColor: p.subtle,
    highlightColor: Colors.transparent,
    extensions: [KazuThemeExtension(p)],
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: p.brandAccent,
      onPrimary: p.onAccent,
      secondary: p.brandAccent,
      onSecondary: p.onAccent,
      error: p.textPrimary,
      onError: p.surface,
      surface: p.surface,
      onSurface: p.textPrimary,
      outline: p.border,
    ),
    textTheme: baseTextTheme.copyWith(
      headlineSmall: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        color: p.textPrimary,
        letterSpacing: -0.3,
      ),
      titleLarge: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: p.textPrimary,
      ),
      titleMedium: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: p.textPrimary,
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: p.textBody,
      ),
      bodySmall: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: p.textMuted,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: p.canvas,
      foregroundColor: p.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: kSystemBarStyle,
      titleTextStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: p.textPrimary,
        letterSpacing: -0.2,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: p.brandAccent,
        foregroundColor: p.onAccent,
        elevation: 0,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
        ),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.textPrimary,
        backgroundColor: p.surface,
        elevation: 0,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        side: BorderSide(color: p.border, width: 1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
        ),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.textPrimary,
        minimumSize: const Size(44, 44),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
        ),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      hintStyle: TextStyle(color: p.textMuted, fontSize: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
        borderSide: BorderSide(color: p.inputBorder, width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
        borderSide: BorderSide(color: p.inputBorder, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KazuPalette.radiusControl),
        borderSide: BorderSide(color: p.brandAccent, width: 1.5),
      ),
    ),
    dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
    sliderTheme: SliderThemeData(
      activeTrackColor: p.brandAccent,
      inactiveTrackColor: p.subtle,
      thumbColor: p.textPrimary,
      overlayColor: p.brandAccent.withValues(alpha: 0.14),
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return p.onAccent;
        return p.textMuted;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return p.brandAccent;
        return p.subtle;
      }),
      trackOutlineColor: WidgetStateProperty.all(p.border),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KazuPalette.radiusCard),
        side: BorderSide(color: p.border, width: 1),
      ),
    ),
  );
}
