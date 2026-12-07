import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/screens/merchant_app_shell.dart';
import 'package:qat_link/screens/customer_details_screen.dart';
import 'package:qat_link/screens/fin08_merchant_book_screen.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/fin13_ledger_gateway.dart';
import 'fin08_merchant_book_screen_test.dart' show MerchantGatewayFake;

class _LinkedGateway extends MerchantGatewayFake
    implements Fin08MerchantRelationshipsGateway {
  @override
  Future<Fin08Page<Fin08MerchantRelationship>> merchantRelationships(
          {String? cursor, int limit = 50}) async =>
      Fin08Page([
        Fin08MerchantRelationship(
            id: 'relationship-1',
            contactId: 'contact-1',
            contactName: 'عميل التاجر',
            status: 'approved',
            createdAt: DateTime.utc(2026, 12, 1))
      ], null);
}

class _EmptyLedger implements Fin13LedgerGateway {
  @override
  Future<Fin13Page> operations(String relationshipId,
          {String? cursor, int limit = 50}) async =>
      const Fin13Page([], null);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  testWidgets(
      'merchant book stays in the shell and bottom home leaves its stack',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: MerchantAppShell(
          isDark: false,
          onToggleTheme: () {},
          merchantId: 'merchant-1',
          gateway: MerchantGatewayFake(),
          readOnly: true),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('merchant_quick_add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quick_action_addDebt')));
    await tester.pumpAndSettle();
    expect(find.byType(Fin08MerchantBookScreen), findsOneWidget);
    expect(
        find.byKey(const Key('merchant_nav_0')).hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const Key('merchant_nav_0')));
    await tester.pumpAndSettle();
    expect(find.byType(Fin08MerchantBookScreen), findsNothing);
    expect(find.text('أرصدة المتجر'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'system back closes inline customer detail without leaving the account',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: MerchantAppShell(
          isDark: false,
          onToggleTheme: () {},
          merchantId: 'merchant-1',
          gateway: _LinkedGateway(),
          ledgerGateway: _EmptyLedger(),
          readOnly: true),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('merchant_nav_3')));
    await tester.pumpAndSettle();
    final card = find.byKey(const Key('customer_contact-1_yer'));
    await tester.scrollUntilVisible(card, 180,
        scrollable: find
            .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down)
            .hitTestable()
            .first);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(CustomerDetailsScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(CustomerDetailsScreen), findsNothing);
    expect(find.byType(MerchantAppShell), findsOneWidget);
    expect(
        find.byKey(const Key('merchant_nav_3')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
