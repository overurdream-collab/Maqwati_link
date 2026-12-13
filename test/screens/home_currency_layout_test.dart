import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/financial_totals.dart';
import 'package:qat_link/screens/customer_app_shell.dart';
import 'package:qat_link/screens/home_screen.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/theme/app_theme.dart';

void main() {
  for (final (width, scale, dark) in [
    (360.0, 1.0, false),
    (320.0, 2.0, true)
  ]) {
    testWidgets('home cards match the ad across roles at width $width, scale $scale',
        (tester) async {
      tester.view.physicalSize = Size(width, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final merchant = AppState();
      final customer = AppState();
      addTearDown(merchant.dispose);
      addTearDown(customer.dispose);
      merchant.financialTotals.value = {
        '*': [
          FinancialCurrencyTotals({
            'currency': 'YER',
            'approved_debts': '1234567890.25',
            'approved_payments': '5.25',
            'pending_debts': '800',
            'pending_payments': '0',
            'rejected_debts': '0',
            'rejected_payments': '0',
            'pending_count': '1',
            'rejected_count': '0',
          }),
        ],
      };
      final sizes = <List<Size>>[];
      for (final asMerchant in [true, false]) {
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.build(dark: dark, pink: dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
          home: Scaffold(
            body: asMerchant
                ? HomeScreen(state: merchant)
                : CustomerHomeScreen(
                    state: customer,
                    customerId: null,
                    merchantNames: const {},
                    onOpenMovements: () {},
                    onOpenMerchants: () {},
                    onReviewClaims: () {},
                  ),
          ),
        ));
        await tester.pump();
        final carousel = find.byKey(const Key('home_currency_carousel'));
        final ad = find.byKey(const Key('home_campaign_carousel'));
        expect(tester.getSize(carousel), tester.getSize(ad));
        expect(tester.getSize(carousel), Size(width - 28, 174));
        final roleSizes = <Size>[];
        for (final code in ['yer', 'sar', 'usd']) {
          await tester.tap(find.byKey(ValueKey('home_currency_select_$code')));
          await tester.pumpAndSettle();
          final card = find.byKey(ValueKey('home_currency_$code'));
          expect(tester.getRect(card), tester.getRect(carousel));
          roleSizes.add(tester.getSize(card));
          if (!asMerchant) {
            expect(find.descendant(of: card, matching: find.text('—')),
                findsOneWidget);
          }
        }
        if (!asMerchant) {
          expect(find.text('الرصيد يتطلب تسجيل دخول موثق'), findsOneWidget);
        }
        sizes.add(roleSizes);
        expect(tester.takeException(), isNull);
      }
      for (var index = 0; index < sizes.first.length; index++) {
        expect(
            sizes.first[index].width, closeTo(sizes.last[index].width, 0.01));
        expect(
            sizes.first[index].height, closeTo(sizes.last[index].height, 0.01));
      }
    });
  }
}
