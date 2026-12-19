import 'package:flutter/material.dart';

/// Design tokens beyond Material's ColorScheme. Read with `context.c`.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.text,
    required this.text2,
    required this.text3,
    required this.divider,
    required this.primary,
    required this.onPrimary,
    required this.primarySoft,
    required this.nexa,
    required this.nexaSoft,
    required this.online,
    required this.away,
    required this.busy,
    required this.danger,
    required this.unread,
    required this.mentionBg,
    required this.tick,
    required this.shadow,
  });

  final Color bg;
  final Color surface;

  /// Search fields, chips, input pill.
  final Color surface2;
  final Color text;
  final Color text2;
  final Color text3;
  final Color divider;
  final Color primary;
  final Color onPrimary;
  final Color primarySoft;

  /// Nexa (AI) accent, so an assistant message is recognisable at a glance.
  final Color nexa;
  final Color nexaSoft;
  final Color online;
  final Color away;
  final Color busy;
  final Color danger;
  final Color unread;
  final Color mentionBg;

  /// Blue double tick (read).
  final Color tick;
  final Color shadow;

  static const light = AppColors(
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFF2F4F7),
    text: Color(0xFF111827),
    text2: Color(0xFF6B7280),
    text3: Color(0xFF9CA3AF),
    divider: Color(0xFFECEEF2),
    primary: Color(0xFF2563EB),
    onPrimary: Color(0xFFFFFFFF),
    primarySoft: Color(0xFFE8EFFD),
    nexa: Color(0xFF7C3AED),
    nexaSoft: Color(0xFFF1EBFE),
    online: Color(0xFF22C55E),
    away: Color(0xFFF59E0B),
    busy: Color(0xFFEF4444),
    danger: Color(0xFFEF4444),
    unread: Color(0xFF2563EB),
    mentionBg: Color(0x1F2563EB),
    tick: Color(0xFF3B82F6),
    shadow: Color(0x14101828),
  );

  static const dark = AppColors(
    bg: Color(0xFF0B0F17),
    surface: Color(0xFF141A24),
    surface2: Color(0xFF1C2330),
    text: Color(0xFFE5E7EB),
    text2: Color(0xFF9CA3AF),
    text3: Color(0xFF6B7280),
    divider: Color(0xFF232B38),
    primary: Color(0xFF4C8DFF),
    onPrimary: Color(0xFFFFFFFF),
    primarySoft: Color(0xFF1A2A4A),
    nexa: Color(0xFFA78BFA),
    nexaSoft: Color(0xFF261E3D),
    online: Color(0xFF22C55E),
    away: Color(0xFFF59E0B),
    busy: Color(0xFFF87171),
    danger: Color(0xFFF87171),
    unread: Color(0xFF4C8DFF),
    mentionBg: Color(0x334C8DFF),
    tick: Color(0xFF60A5FA),
    shadow: Color(0x00000000),
  );

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      surface2: l(surface2, other.surface2),
      text: l(text, other.text),
      text2: l(text2, other.text2),
      text3: l(text3, other.text3),
      divider: l(divider, other.divider),
      primary: l(primary, other.primary),
      onPrimary: l(onPrimary, other.onPrimary),
      primarySoft: l(primarySoft, other.primarySoft),
      nexa: l(nexa, other.nexa),
      nexaSoft: l(nexaSoft, other.nexaSoft),
      online: l(online, other.online),
      away: l(away, other.away),
      busy: l(busy, other.busy),
      danger: l(danger, other.danger),
      unread: l(unread, other.unread),
      mentionBg: l(mentionBg, other.mentionBg),
      tick: l(tick, other.tick),
      shadow: l(shadow, other.shadow),
    );
  }
}

extension AppColorsX on BuildContext {
  AppColors get c => Theme.of(this).extension<AppColors>()!;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}

/// Readable text colour for any background (custom bubble colours): the one
/// of near-black / white with the higher contrast ratio.
Color onColor(Color bg) {
  const dark = Color(0xFF111827);
  final l = bg.computeLuminance();
  final onWhite = 1.05 / (l + 0.05);
  final onDark = (l + 0.05) / (dark.computeLuminance() + 0.05);
  return onDark >= onWhite ? dark : Colors.white;
}
