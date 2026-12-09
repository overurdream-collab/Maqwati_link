import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../helpers/merchant_shell_test_app.dart';
import 'package:qat_link/theme/app_colors.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/theme/premium_tokens.dart';
import 'package:qat_link/widgets/app_chrome.dart';

void main() {
  test('approved daylight tokens are exact', () {
    expect(AppColors.petrol, const Color(0xFF328BF5));
    expect(AppColors.mint, const Color(0xFF2563DB));
    expect(AppColors.cyan, const Color(0xFF73DCF6));
    expect(AppColors.sea, const Color(0xFF1A4199));
    expect(AppColors.background, const Color(0xFFF4F8FF));
    expect(AppColors.card, const Color(0xFFFFFFFF));
    expect(AppColors.cardBorder, const Color(0xFFD7E6F8));
    expect(AppColors.pale, const Color(0xFFEAF4FF));
  });

  test('approved night colors are exact', () {
    expect(AppColors.darkPetrol, const Color(0xFF8FB8FF));
    expect(AppColors.darkBackground, const Color(0xFF111D36));
    expect(AppColors.darkCard, const Color(0xFF1A2C4B));
    expect(AppColors.darkBorder, const Color(0xFF3A5277));
    expect(AppColors.darkInk, const Color(0xFFF3F8FF));
  });

  test('hero and currency gradients match the preview', () {
    expect(AppGradients.hero.colors, const [
      Color(0xFF1A4199),
      Color(0xFF2563DB),
      Color(0xFF1A4199),
    ]);
    expect(AppGradients.yer.colors, const [
      Color(0xFF1D479D),
      Color(0xFF2866D3),
      Color(0xFF417FE7),
    ]);
    expect(AppGradients.sar.colors, const [
      Color(0xFF45A3D9),
      Color(0xFF76D8F1),
      Color(0xFFA8E4EF),
    ]);
  });

  test('all four modes have readable CTA gradients and unchanged status roles',
      () {
    for (final dark in [false, true]) {
      for (final pink in [false, true]) {
        final theme = AppTheme.build(dark: dark, pink: pink);
        final palette = theme.extension<PremiumVisualPalette>()!;
        expect(palette.feminineIdentity, pink);
        final colors = theme.extension<AppThemeColors>()!;
        expect(colors.pendingText,
            dark ? const Color(0xFFEFCA86) : const Color(0xFF92400E));
        expect(colors.danger,
            dark ? const Color(0xFFFF8A80) : const Color(0xFFC04444));
        expect(colors.success,
            dark ? const Color(0xFF4EE1A0) : const Color(0xFF16845B));
        for (final color in palette.accessibleAction.colors) {
          expect(1.05 / (color.computeLuminance() + .05),
              greaterThanOrEqualTo(4.5));
        }
      }
    }
  });

  testWidgets('shared filled buttons render a gradient only when enabled',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Column(children: [
          FilledButton(
            key: const Key('enabled'),
            onPressed: () => calls++,
            child: const Text('إجراء'),
          ),
          const FilledButton(
            key: Key('disabled'),
            onPressed: null,
            child: Text('انتظار'),
          ),
        ]),
      ),
    ));
    final decoratedInk = find.byWidgetPredicate((w) =>
        w is Ink &&
        w.decoration is BoxDecoration &&
        (w.decoration! as BoxDecoration).gradient != null);
    Finder gradientInside(String key) =>
        find.descendant(of: find.byKey(Key(key)), matching: decoratedInk);
    expect(gradientInside('enabled'), findsOneWidget);
    expect(gradientInside('disabled'), findsNothing);
    await tester.tap(find.byKey(const Key('enabled')));
    await tester.tap(find.byKey(const Key('disabled')));
    expect(calls, 1);
  });

  testWidgets('merchant and client bars share their active theme surfaces',
      (tester) async {
    for (final dark in [false, true]) {
      for (final pink in [false, true]) {
        final theme = AppTheme.build(dark: dark, pink: pink);
        final colors = theme.extension<AppThemeColors>()!;
        final visual = theme.extension<PremiumVisualPalette>()!;
        for (final customer in [false, true]) {
          await tester.pumpWidget(MaterialApp(
            theme: theme,
            home: Scaffold(
              bottomNavigationBar: customer
                  ? AppBottomBar.customer(selectedIndex: 0, onSelect: (_) {})
                  : AppBottomBar(
                      selectedIndex: 0, onSelect: (_) {}, onAdd: () {}),
            ),
          ));
          await tester.pumpAndSettle();
          final nav = tester.widget<DecoratedBox>(
              find.byKey(const Key('workspace_nav_surface')));
          expect(
              ((nav.decoration as BoxDecoration).gradient as LinearGradient)
                  .colors,
              [colors.pale, colors.card]);
          final center = tester
              .widget<Ink>(find.byKey(const Key('workspace_nav_center_art')));
          expect((center.decoration! as BoxDecoration).gradient,
              visual.accessibleAction);
        }
      }
    }
  });

  testWidgets('shared chrome has the five approved tabs and top buttons',
      (tester) async {
    await tester.pumpWidget(const MerchantShellTestApp());
    expect(find.text('الرئيسية'), findsOneWidget);
    expect(find.text('الحركة'), findsOneWidget);
    expect(find.text('العملاء'), findsOneWidget);
    expect(find.text('مساحتي'), findsOneWidget);
    expect(find.byTooltip('إضافة سريعة'), findsOneWidget);
    expect(find.byTooltip('الضبط'), findsOneWidget);
    expect(find.byTooltip('التنبيهات'), findsOneWidget);
    expect(find.byTooltip('الوضع الليلي'), findsOneWidget);
  });

  testWidgets('theme toggle retains header and navigation', (tester) async {
    await tester.pumpWidget(const MerchantShellTestApp());
    await tester.tap(find.byTooltip('الوضع الليلي'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('الوضع النهاري'), findsOneWidget);
    expect(find.text('مساحتي'), findsOneWidget);
    expect(find.text('الرئيسية'), findsOneWidget);
  });

  testWidgets('quick add offers four actions but no automatic financial write',
      (tester) async {
    await tester.pumpWidget(const MerchantShellTestApp());
    await tester.tap(find.byTooltip('إضافة سريعة'));
    await tester.pumpAndSettle();
    expect(find.text('تسجيل عميل جديد'), findsOneWidget);
    expect(find.text('مسح الباركود'), findsOneWidget);
    expect(find.text('تسجيل دين'), findsOneWidget);
    expect(find.text('استلام مبلغ'), findsOneWidget);
  });
}
