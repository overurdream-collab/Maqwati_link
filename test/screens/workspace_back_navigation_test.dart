import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/screens/customer_app_shell.dart';
import 'package:qat_link/screens/merchant_app_shell.dart';
import 'package:qat_link/widgets/maqwati_navigation.dart';
import 'package:qat_link/widgets/app_chrome.dart';

void main() {
  Finder getHeading(String title) => find.byWidgetPredicate(
        (widget) => widget is MaqwatiSectionHeading && widget.title == title,
      );

  Finder tab(String label) => find.descendant(
      of: find.byType(AppBottomBar), matching: find.text(label));

  void expectRightArrow(WidgetTester tester, Finder button) {
    final innerIcon = find.descendant(of: button, matching: find.byType(Icon));
    final icon = tester.widget<Icon>(innerIcon);
    expect(icon.icon, Icons.arrow_forward_rounded);
    expect(icon.textDirection, TextDirection.ltr,
        reason: 'The glyph must not be mirrored in the Arabic workspace.');
  }

  testWidgets('shared route bar has a right arrow in Arabic and no root back',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Builder(
      builder: (context) => Scaffold(
        appBar: const MaqwatiAppBar(title: Text('root')),
        body: TextButton(
          onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => const Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(appBar: MaqwatiAppBar(title: Text('nested'))),
            ),
          )),
          child: const Text('open'),
        ),
      ),
    )));
    expect(find.byType(MaqwatiBackButton), findsNothing);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final back = find.byType(MaqwatiBackButton);
    expectRightArrow(tester, back);
    expect(tester.getCenter(back).dx, greaterThan(400));
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('root'), findsOneWidget);
    expect(find.byType(MaqwatiBackButton), findsNothing);
  });

  for (final isMerchant in [true, false]) {
    testWidgets(
      'tab titles and visible return to Home for ${isMerchant ? 'merchant' : 'customer'}',
      (tester) async {
        await tester.pumpWidget(MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: isMerchant
                ? MerchantAppShell(isDark: false, onToggleTheme: () {})
                : CustomerAppShell(isDark: false, onToggleTheme: () {}),
          ),
        ));
        await tester.pumpAndSettle();
        final back = find.byKey(const Key('workspace_tab_back'));
        expect(back, findsNothing);
        for (final label in isMerchant
            ? ['الحركة', 'العملاء', 'مساحتي']
            : ['الحركة', 'التجار', 'استديو', 'اكتشف']) {
          await tester.tap(tab(label));
          await tester.pumpAndSettle();
          expect(getHeading(label), findsOneWidget);
          expectRightArrow(tester, back);
          await tester.tap(back);
          await tester.pumpAndSettle();
          expect(back, findsNothing);
        }
      },
    );
  }

  testWidgets('merchant space local back takes priority over Home back',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Directionality(
      textDirection: TextDirection.rtl,
      child: MerchantAppShell(isDark: false, onToggleTheme: () {}),
    )));
    await tester.pumpAndSettle();
    await tester.tap(tab('مساحتي'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('space_service_bookings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace_tab_back')), findsNothing);
    expectRightArrow(tester, find.byKey(const Key('space_back_to_grid')));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(getHeading('مساحتي'), findsOneWidget);
    expect(find.byKey(const Key('workspace_tab_back')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace_tab_back')), findsNothing);
    expect(find.text('أرصدة المتجر'), findsOneWidget);
  });
}
