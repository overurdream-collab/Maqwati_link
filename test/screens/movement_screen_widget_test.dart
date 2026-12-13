import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/widgets/maqwati_navigation.dart';
import 'package:flutter/material.dart';
import '../helpers/merchant_shell_test_app.dart';

void main() {
  testWidgets('all currencies is rightmost and returns to separate totals',
      (tester) async {
    await tester.pumpWidget(const MerchantShellTestApp());
    await tester.tap(find.text('الحركة'));
    await tester.pumpAndSettle();
    final all = find.text('كل العملات');
    final yer = find.text('YER');
    final sar = find.text('SAR');
    final usd = find.text('USD');
    expect(tester.getCenter(all).dx, greaterThan(tester.getCenter(yer).dx));
    expect(tester.getCenter(yer).dx, greaterThan(tester.getCenter(sar).dx));
    expect(tester.getCenter(sar).dx, greaterThan(tester.getCenter(usd).dx));

    await tester.tap(all);
    await tester.pumpAndSettle();
    final banner = find
        .ancestor(
          of: find.text('إجمالي الحركة للفترة المحددة'),
          matching: find.byWidgetPredicate((w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).gradient != null),
        )
        .first;
    for (final currency in ['YER', 'SAR', 'USD']) {
      expect(
          find.descendant(of: banner, matching: find.textContaining(currency)),
          findsOneWidget);
    }
  });

  testWidgets(
    'movement screen retains approved global header and bottom navigation',
    (tester) async {
      await tester.pumpWidget(const MerchantShellTestApp());
      await tester.tap(find.text('الحركة'));
      await tester.pumpAndSettle();

      final heading = tester
          .widget<MaqwatiSectionHeading>(find.byType(MaqwatiSectionHeading));
      expect(heading.title, 'الحركة');
      expect(heading.icon, Icons.receipt_long_outlined);
      expect(find.byTooltip('العودة للرئيسية'), findsOneWidget);
      expect(find.text('جميع تعاملاتك المالية'), findsOneWidget);
      expect(find.text('إجمالي الحركة للفترة المحددة'), findsOneWidget);
      await _revealReport(tester);
      expect(find.text('كشف الحركة'), findsOneWidget);

      expect(find.byTooltip('الضبط'), findsOneWidget);
      expect(find.byTooltip('التنبيهات'), findsOneWidget);
      expect(find.byTooltip('الوضع الليلي'), findsOneWidget);
      expect(find.byTooltip('إضافة سريعة'), findsOneWidget);

      expect(find.text('الرئيسية'), findsOneWidget);
      expect(find.text('العملاء'), findsOneWidget);
      expect(find.text('مساحتي'), findsOneWidget);
    },
  );

  testWidgets(
    'movement tab keeps theme toggle and requires an authorized export',
    (tester) async {
      await tester.pumpWidget(const MerchantShellTestApp());
      await tester.tap(find.text('الحركة'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('الوضع الليلي'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('الوضع النهاري'), findsOneWidget);

      await _revealReport(tester);
      await tester.tap(find.text('تصدير التقرير'));
      await tester.pumpAndSettle();
      expect(find.text('التصدير متاح فقط من الحساب الموثق المتصل بالخادم.'),
          findsOneWidget);
    },
  );
}

Future<void> _revealReport(WidgetTester tester) async {
  final scrollable = find
      .byWidgetPredicate((widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down)
      .hitTestable()
      .first;
  await tester.scrollUntilVisible(find.text('تصدير التقرير'), 250,
      scrollable: scrollable);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}
