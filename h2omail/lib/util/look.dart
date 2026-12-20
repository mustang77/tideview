import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Light / dark / follow-the-system choice, remembered on the device.
class ThemeController {
  static const _key = 'themeMode';
  static final ValueNotifier<ThemeMode> mode = ValueNotifier(ThemeMode.system);

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      mode.value = switch (p.getString(_key)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } catch (_) {}
  }

  static Future<void> set(ThemeMode m) async {
    mode.value = m;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, m.name);
    } catch (_) {}
  }

  /// The toggle in the top bar: flips what is on screen now (a "system" user
  /// gets the opposite of the system look, saved as an explicit choice).
  static Future<void> toggle(BuildContext context) =>
      set(Theme.of(context).brightness == Brightness.dark
          ? ThemeMode.light
          : ThemeMode.dark);
}

/// Gmail-like surfaces that the Material scheme does not name.
@immutable
class MailLook extends ThemeExtension<MailLook> {
  final Color page; // behind everything (Gmail's #f6f8fc)
  final Color card; // the rounded list / reader card
  final Color rowRead; // a read row is a shade off the card
  final Color line;
  final Color searchFill;
  final Color star;
  final Color chip;

  const MailLook({
    required this.page,
    required this.card,
    required this.rowRead,
    required this.line,
    required this.searchFill,
    required this.star,
    required this.chip,
  });

  static MailLook of(BuildContext context) =>
      Theme.of(context).extension<MailLook>() ??
      MailLook.forScheme(Theme.of(context).colorScheme);

  factory MailLook.forScheme(ColorScheme s) {
    final dark = s.brightness == Brightness.dark;
    final page = dark ? const Color(0xFF1B1C1F) : const Color(0xFFF6F8FC);
    final card = dark ? const Color(0xFF26272B) : Colors.white;
    return MailLook(
      page: page,
      card: card,
      rowRead: dark ? const Color(0xFF232428) : const Color(0xFFF6F8FC),
      line: dark ? const Color(0xFF3A3B3F) : const Color(0xFFE6E8EC),
      searchFill: Color.alphaBlend(
          s.primary.withValues(alpha: dark ? .16 : .09), card),
      star: const Color(0xFFF4B400),
      chip: dark ? const Color(0xFF33353A) : const Color(0xFFEEF1F6),
    );
  }

  @override
  MailLook copyWith() => this;

  @override
  MailLook lerp(ThemeExtension<MailLook>? other, double t) {
    if (other is! MailLook) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return MailLook(
      page: l(page, other.page),
      card: l(card, other.card),
      rowRead: l(rowRead, other.rowRead),
      line: l(line, other.line),
      searchFill: l(searchFill, other.searchFill),
      star: l(star, other.star),
      chip: l(chip, other.chip),
    );
  }
}

ThemeData buildMailTheme(Color seed, Brightness b, TextTheme text) {
  var scheme = ColorScheme.fromSeed(seedColor: seed, brightness: b);
  final look = MailLook.forScheme(scheme);
  final dark = b == Brightness.dark;
  scheme = scheme.copyWith(
    surface: look.card,
    onSurface: dark ? const Color(0xFFE3E3E3) : const Color(0xFF1F1F1F),
    onSurfaceVariant: dark ? const Color(0xFFC4C7C5) : const Color(0xFF444746),
    outlineVariant: look.line,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    textTheme: text,
    scaffoldBackgroundColor: look.page,
    canvasColor: look.page,
    dividerTheme: DividerThemeData(color: look.line, space: 1, thickness: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: look.page,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: look.card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.horizontal(right: Radius.circular(16))),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Color(0xFF323232),
      contentTextStyle: TextStyle(color: Color(0xFFF1F1F1)),
      actionTextColor: Color(0xFF8AB4F8),
    ),
    extensions: [look],
  );
}
