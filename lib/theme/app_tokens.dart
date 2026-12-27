import 'package:flutter/material.dart';

enum PlayerBackgroundStyle {
  gradient(
    'Color Gradient',
    'Smooth top-to-bottom gradient from album artwork',
  ),
  ambientBlur('Ambient Blur', 'Blurred album artwork with soft drifting color'),
  solid('Solid AMOLED', 'Pure black background with no color tint');

  const PlayerBackgroundStyle(this.label, this.subtitle);
  final String label;
  final String subtitle;
}

enum NowPlayingLayout {
  classic('Standard', 'Framed artwork with a header above the cover'),
  immersive(
    'Immersive',
    'Artwork takes center stage with controls below',
  );

  const NowPlayingLayout(this.label, this.subtitle);
  final String label;
  final String subtitle;
}

/// Clean UI tokens tuned for a monochrome AMOLED Dark aesthetic
/// (`#000000` canvas, `#0E0E11` surfaces, `#FFFFFF` accent, monochrome text).
@immutable
class KazuPalette {
  const KazuPalette({
    required this.isDark,
    required this.canvas,
    required this.surface,
    required this.subtle,
    required this.border,
    required this.inputBorder,
    required this.textPrimary,
    required this.textBody,
    required this.textMuted,
    required this.iconIdle,
    required this.iconActive,
    required this.toastBg,
    required this.toastText,
    required this.brandAccent,
    required this.brandAccentPressed,
    required this.onAccent,
  });

  final bool isDark;
  final Color canvas;
  final Color surface;
  final Color subtle;
  final Color border;
  final Color inputBorder;
  final Color textPrimary;
  final Color textBody;
  final Color textMuted;
  final Color iconIdle;
  final Color iconActive;
  final Color toastBg;
  final Color toastText;
  final Color brandAccent;
  final Color brandAccentPressed;
  final Color onAccent;

  static const amoledDark = KazuPalette(
    isDark: true,
    canvas: Color(0xFF000000),
    surface: Color(0xFF0E0E11),
    subtle: Color(0xFF18181D),
    border: Color(0xFF22242C),
    inputBorder: Color(0xFF2E313D),
    textPrimary: Color(0xFFFFFFFF),
    textBody: Color(0xFFD4D4D8),
    textMuted: Color(0xFF9CA3AF),
    iconIdle: Color(0xFF71717A),
    iconActive: Color(0xFFFFFFFF),
    toastBg: Color(0xFF18181D),
    toastText: Color(0xFFFFFFFF),
    brandAccent: Color(0xFFFFFFFF),
    brandAccentPressed: Color(0xFFE4E4E7),
    onAccent: Color(0xFF000000),
  );

  static const light = KazuPalette(
    isDark: false,
    canvas: Color(0xFFF8FAFC),
    surface: Color(0xFFFFFFFF),
    subtle: Color(0xFFF1F5F9),
    border: Color(0xFFE2E8F0),
    inputBorder: Color(0xFFCBD5E1),
    textPrimary: Color(0xFF0F172A),
    textBody: Color(0xFF334155),
    textMuted: Color(0xFF64748B),
    iconIdle: Color(0xFF94A3B8),
    iconActive: Color(0xFF475569),
    toastBg: Color(0xFF0F172A),
    toastText: Color(0xFFF1F5F9),
    brandAccent: Color(0xFF0F172A),
    brandAccentPressed: Color(0xFF1E293B),
    onAccent: Color(0xFFFFFFFF),
  );

  Color albumTintOverlay(Color color) =>
      color.withValues(alpha: isDark ? 0.42 : 0.18);

  static const double radiusCompact = 6;
  static const double radiusControl = 8;
  static const double radiusCard = 12;
  static const double radiusSheet = 16;
}

class KazuThemeExtension extends ThemeExtension<KazuThemeExtension> {
  const KazuThemeExtension(this.palette);

  final KazuPalette palette;

  @override
  KazuThemeExtension copyWith({KazuPalette? palette}) {
    return KazuThemeExtension(palette ?? this.palette);
  }

  @override
  KazuThemeExtension lerp(ThemeExtension<KazuThemeExtension>? other, double t) {
    if (other is! KazuThemeExtension) return this;
    return t < 0.5 ? this : other;
  }
}

extension KazuPaletteContext on BuildContext {
  KazuPalette get palette =>
      Theme.of(this).extension<KazuThemeExtension>()?.palette ??
      KazuPalette.amoledDark;
}
