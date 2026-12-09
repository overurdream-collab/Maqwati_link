import 'package:flutter/material.dart';

import 'app_colors.dart';
import 'premium_tokens.dart';

/// Single theme source for all RTL pages. Shared chrome is deliberately
/// outside individual pages, so the Movement page can be replaced safely.
abstract final class AppTheme {
  static ThemeData get light => build(dark: false);
  static ThemeData get dark => build(dark: true);

  static ThemeData build({required bool dark, bool pink = false}) =>
      _build(dark, pink: pink);

  static ThemeData _build(bool isDark, {bool pink = false}) {
    final c = pink
        ? (isDark ? AppThemeColors.pinkDark : AppThemeColors.pink)
        : (isDark ? AppThemeColors.dark : AppThemeColors.light);
    final visual = PremiumVisualPalette.select(pink: pink, dark: isDark);
    final scheme = ColorScheme(
      brightness: isDark ? Brightness.dark : Brightness.light,
      primary: c.petrol,
      onPrimary: isDark ? c.background : (pink ? Colors.white : c.text),
      primaryContainer: c.pale,
      onPrimaryContainer: c.text,
      secondary: c.mint,
      onSecondary: c.text,
      secondaryContainer: c.pale,
      onSecondaryContainer: c.text,
      tertiary: c.cyan,
      onTertiary: c.text,
      tertiaryContainer: c.pale,
      onTertiaryContainer: c.text,
      error: c.danger,
      onError: isDark ? AppColors.ink : Colors.white,
      errorContainer: c.pendingBackground,
      onErrorContainer: c.pendingText,
      surface: c.card,
      onSurface: c.text,
      surfaceContainerHighest: c.pale,
      onSurfaceVariant: c.muted,
      outline: c.cardBorder,
      outlineVariant: c.cardBorder,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: c.text,
      onInverseSurface: c.card,
      inversePrimary: isDark ? c.mint : c.petrol,
    );
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: 'Cairo',
      fontFamilyFallback: const ['NotoSansArabic', 'NotoSans'],
      colorScheme: scheme,
      brightness: scheme.brightness,
      scaffoldBackgroundColor: c.background,
      visualDensity: VisualDensity.standard,
      extensions: [c, visual],
    );
    return base.copyWith(
      // Unified Cairo typography; finance statuses retain semantic colors.
      textTheme: base.textTheme.apply(
        fontFamily: 'Cairo',
        bodyColor: c.text,
        displayColor: c.text,
      ),
      primaryTextTheme: base.primaryTextTheme.apply(
        fontFamily: 'Cairo',
        bodyColor: c.text,
        displayColor: c.text,
      ),
      iconTheme: IconThemeData(color: c.text),
      appBarTheme: AppBarTheme(
        backgroundColor: c.background,
        foregroundColor: c.text,
        elevation: 0,
        centerTitle: false,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: c.card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(30),
          side: BorderSide(color: c.cardBorder),
        ),
      ),
      dividerTheme: DividerThemeData(color: c.cardBorder, thickness: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.card,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide(color: c.cardBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: c.cardBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          foregroundColor: Colors.white,
          textStyle: const TextStyle(fontFamily: 'Cairo'),
          backgroundColor: c.petrol,
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
        ).copyWith(
          backgroundBuilder: (context, states, child) => states
                  .contains(WidgetState.disabled)
              ? child ?? const SizedBox.shrink()
              : Ink(
                  decoration: BoxDecoration(gradient: visual.accessibleAction),
                  child: child,
                ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: visual.accessibleAction.colors.first,
        foregroundColor: Colors.white,
      ),
      // Shared component styling prevents per-page brand drift.
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.link,
          textStyle:
              const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.link,
          minimumSize: const Size(48, 46),
          side: BorderSide(color: c.cardBorder, width: 1.3),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle:
              const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
            textStyle: WidgetStatePropertyAll(TextStyle(fontFamily: 'Cairo'))),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: c.card,
        selectedColor: c.pale,
        side: BorderSide(color: c.cardBorder),
        labelStyle: TextStyle(color: c.text, fontFamily: 'Cairo'),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.card,
        modalBackgroundColor: c.card,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.text,
        contentTextStyle: TextStyle(color: c.card),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }
}
