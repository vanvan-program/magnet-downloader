import 'package:material_ui/material_ui.dart';

/// Design tokens matching the YukiDL HTML redesign (light & dark palettes).
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.bg,
    required this.panel,
    required this.panel2,
    required this.line,
    required this.text,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.accentSoft,
    required this.ok,
    required this.okSoft,
    required this.warn,
    required this.warnSoft,
    required this.err,
    required this.errSoft,
    required this.seed,
    required this.seedSoft,
    required this.idle,
    required this.idleSoft,
  });

  final Color bg;
  final Color panel;
  final Color panel2;
  final Color line;
  final Color text;
  final Color muted;
  final Color faint;
  final Color accent;
  final Color accentSoft;
  final Color ok;
  final Color okSoft;
  final Color warn;
  final Color warnSoft;
  final Color err;
  final Color errSoft;
  final Color seed;
  final Color seedSoft;
  final Color idle;
  final Color idleSoft;

  static const light = AppColors(
    bg: Color(0xFFF5F6F8),
    panel: Color(0xFFFFFFFF),
    panel2: Color(0xFFF1F3F6),
    line: Color(0xFFE4E7EC),
    text: Color(0xFF141820),
    muted: Color(0xFF5F6675),
    faint: Color(0xFF9AA1AE),
    accent: Color(0xFF2F6FED),
    accentSoft: Color(0xFFE8EFFD),
    ok: Color(0xFF16A34A),
    okSoft: Color(0xFFE6F6EC),
    warn: Color(0xFFD97706),
    warnSoft: Color(0xFFFDF3E2),
    err: Color(0xFFDC2626),
    errSoft: Color(0xFFFDECEC),
    seed: Color(0xFF7C3AED),
    seedSoft: Color(0xFFF1EAFD),
    idle: Color(0xFF8A93A3),
    idleSoft: Color(0xFFEEF0F3),
  );

  static const dark = AppColors(
    bg: Color(0xFF0D1015),
    panel: Color(0xFF151A21),
    panel2: Color(0xFF1B212A),
    line: Color(0xFF252C37),
    text: Color(0xFFE7EAF0),
    muted: Color(0xFF9AA3B2),
    faint: Color(0xFF677080),
    accent: Color(0xFF5B8EF5),
    accentSoft: Color(0xFF18243B),
    ok: Color(0xFF34C26B),
    okSoft: Color(0xFF13261A),
    warn: Color(0xFFF0A43A),
    warnSoft: Color(0xFF2A2013),
    err: Color(0xFFF26464),
    errSoft: Color(0xFF2C1616),
    seed: Color(0xFFA78BFA),
    seedSoft: Color(0xFF221B35),
    idle: Color(0xFF7D8696),
    idleSoft: Color(0xFF1F252E),
  );

  (Color fg, Color soft) statusPair(String status) {
    switch (status) {
      case 'downloading':
      case 'parsing':
        return (accent, accentSoft);
      case 'pending':
        return (warn, warnSoft);
      case 'done':
        return (ok, okSoft);
      case 'seeding':
        return (seed, seedSoft);
      case 'error':
        return (err, errSoft);
      default:
        return (idle, idleSoft);
    }
  }

  static AppColors of(BuildContext context) {
    return Theme.of(context).extension<AppColors>() ??
        (Theme.of(context).brightness == Brightness.dark ? dark : light);
  }

  @override
  AppColors copyWith({
    Color? bg,
    Color? panel,
    Color? panel2,
    Color? line,
    Color? text,
    Color? muted,
    Color? faint,
    Color? accent,
    Color? accentSoft,
    Color? ok,
    Color? okSoft,
    Color? warn,
    Color? warnSoft,
    Color? err,
    Color? errSoft,
    Color? seed,
    Color? seedSoft,
    Color? idle,
    Color? idleSoft,
  }) {
    return AppColors(
      bg: bg ?? this.bg,
      panel: panel ?? this.panel,
      panel2: panel2 ?? this.panel2,
      line: line ?? this.line,
      text: text ?? this.text,
      muted: muted ?? this.muted,
      faint: faint ?? this.faint,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      ok: ok ?? this.ok,
      okSoft: okSoft ?? this.okSoft,
      warn: warn ?? this.warn,
      warnSoft: warnSoft ?? this.warnSoft,
      err: err ?? this.err,
      errSoft: errSoft ?? this.errSoft,
      seed: seed ?? this.seed,
      seedSoft: seedSoft ?? this.seedSoft,
      idle: idle ?? this.idle,
      idleSoft: idleSoft ?? this.idleSoft,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      bg: Color.lerp(bg, other.bg, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      panel2: Color.lerp(panel2, other.panel2, t)!,
      line: Color.lerp(line, other.line, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      faint: Color.lerp(faint, other.faint, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      ok: Color.lerp(ok, other.ok, t)!,
      okSoft: Color.lerp(okSoft, other.okSoft, t)!,
      warn: Color.lerp(warn, other.warn, t)!,
      warnSoft: Color.lerp(warnSoft, other.warnSoft, t)!,
      err: Color.lerp(err, other.err, t)!,
      errSoft: Color.lerp(errSoft, other.errSoft, t)!,
      seed: Color.lerp(seed, other.seed, t)!,
      seedSoft: Color.lerp(seedSoft, other.seedSoft, t)!,
      idle: Color.lerp(idle, other.idle, t)!,
      idleSoft: Color.lerp(idleSoft, other.idleSoft, t)!,
    );
  }
}

class AppTheme {
  static ThemeData light() => _build(Brightness.light, AppColors.light);
  static ThemeData dark() => _build(Brightness.dark, AppColors.dark);

  static ThemeData _build(Brightness brightness, AppColors c) {
    final scheme = ColorScheme.fromSeed(
      seedColor: c.accent,
      brightness: brightness,
      surface: c.panel,
      error: c.err,
    ).copyWith(
      primary: c.accent,
      surface: c.panel,
      surfaceContainerHighest: c.panel2,
      outline: c.line,
      outlineVariant: c.line,
      onSurface: c.text,
      onSurfaceVariant: c.muted,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.bg,
      dividerColor: c.line,
      cardTheme: CardThemeData(
        color: c.panel,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: c.line),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.panel,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: c.line),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        insetPadding: const EdgeInsets.fromLTRB(20, 0, 20, 72),
      ),
      extensions: [c],
    );
  }
}
