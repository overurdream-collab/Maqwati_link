import 'package:decimal/decimal.dart';
import 'package:qat_link/models/app_models.dart';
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

class _DetailGateway extends _LinkedGateway {
  final sent = <(String, MovementType, CurrencyCode, Decimal, String)>[];
  @override
  Future<Fin08ClaimReceipt> createMerchantClaim({
    required String contactId,
    required Decimal amount,
    required CurrencyCode currency,
    required String idempotencyKey,
    String? description,
    MovementType type = MovementType.debt,
  }) async {
    sent.add((contactId, type, currency, amount, idempotencyKey));
    return Fin08ClaimReceipt(claimId: 'claim-${sent.length}', replayed: false);
  }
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
      'customer tab opens the independent merchant book and Home leaves its stack',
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
    await tester.tap(find.byKey(const Key('merchant_nav_3')));
    await tester.pumpAndSettle();
    final bookButton = find.byKey(const Key('customers_open_claims_book'));
    await tester.scrollUntilVisible(bookButton, 100,
        scrollable: find.byType(Scrollable).hitTestable().first);
    await tester.tap(bookButton);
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
      'account details submit both transactions to the same verified contact',
      (tester) async {
    final gateway = _DetailGateway();
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: MerchantAppShell(
          isDark: false,
          onToggleTheme: () {},
          merchantId: 'merchant-1',
          gateway: gateway,
          ledgerGateway: _EmptyLedger(),
          readOnly: true,
        )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('merchant_nav_3')));
    await tester.pumpAndSettle();
    final name = find.text('عميل التاجر');
    await tester.scrollUntilVisible(name, 180,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .hitTestable()
            .first);
    await tester.tap(name.hitTestable());
    await tester.pumpAndSettle();
    for (final action in ['debt', 'payment']) {
      final button = find.byKey(Key('customer_details_add_$action'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('fin08_claim_amount')), '20.5000');
      await tester.tap(find.byKey(const Key('fin08_save_claim')));
      await tester.pumpAndSettle();
    }
    expect(gateway.sent.map((r) => r.$1), ['contact-1', 'contact-1']);
    expect(gateway.sent.map((r) => r.$2),
        [MovementType.debt, MovementType.payment]);
    expect(
        gateway.sent.every(
            (r) => r.$3 == CurrencyCode.yer && r.$4 == Decimal.parse('20.5')),
        isTrue);
    expect(gateway.sent.map((r) => r.$5).toSet(), hasLength(2));
    expect(find.byType(CustomerDetailsScreen), findsOneWidget);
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
    final name = find.text('عميل التاجر');
    await tester.scrollUntilVisible(name, 180,
        scrollable: find
            .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down)
            .hitTestable()
            .first);
    await tester.tap(name.hitTestable());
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
