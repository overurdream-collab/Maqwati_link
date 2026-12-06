import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/screens/merchant_app_shell.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/widgets/quick_actions/quick_actions_sheet.dart';
import 'fin08_merchant_book_screen_test.dart' show MerchantGatewayFake;

void main() {
  Future<void> open(WidgetTester tester, MerchantGatewayFake gateway) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light,
      home: Directionality(textDirection: TextDirection.rtl,
        child: MerchantAppShell(isDark: false, onToggleTheme: () {},
          readOnly: true, merchantId: 'merchant-1', gateway: gateway))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إضافة سريعة'));
    await tester.pumpAndSettle();
    expect(find.byType(QuickActionsSheet), findsOneWidget);
  }

  testWidgets('verified plus opens four actions; payment selection opens payment form without writing', (tester) async {
    final gateway = MerchantGatewayFake();
    await open(tester, gateway);
    await tester.tap(find.byKey(const Key('quick_action_addAmount')));
    await tester.pumpAndSettle();
    expect(find.text('اختر العميل لاستلام مبلغ'), findsOneWidget);
    await tester.tap(find.byKey(const Key('fin08_contact_contact-1')));
    await tester.pumpAndSettle();
    expect(find.text('دفعة معلق — عميل التاجر'), findsOneWidget);
    expect(find.byKey(const Key('fin08_save_claim')), findsOneWidget);
    expect(gateway.attempts, 0);
  });

  testWidgets('verified new customer opens server contact form', (tester) async {
    final gateway = MerchantGatewayFake();
    await open(tester, gateway);
    await tester.tap(find.byKey(const Key('quick_action_addCustomer')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fin08_contact_name')), findsOneWidget);
    expect(find.byKey(const Key('fin08_save_contact')), findsOneWidget);
    expect(gateway.lastContactName, isNull);
  });

  testWidgets('QR placeholder can close or continue to manual server entry without adding a relationship', (tester) async {
    final gateway = MerchantGatewayFake();
    await open(tester, gateway);
    await tester.tap(find.byKey(const Key('quick_action_scanCustomerCode')));
    await tester.pumpAndSettle();
    expect(find.textContaining('في تحديث لاحق'), findsOneWidget);
    expect(gateway.lastContactName, isNull);
    await tester.tap(find.text('تسجيل العميل يدويًا'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fin08_contact_phone')), findsOneWidget);
  });
}
