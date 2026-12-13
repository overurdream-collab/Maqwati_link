import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/models/financial_totals.dart';
import 'package:qat_link/screens/customer_details_screen.dart';
import 'package:qat_link/screens/customers_screen.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/widgets/customers/merchant_currency_balance_strip.dart';

FinancialCurrencyTotals totals(String currency, String debt, String paid) =>
    FinancialCurrencyTotals({
      'currency': currency,
      'approved_debts': debt,
      'approved_payments': paid,
      'pending_debts': '99999',
      'pending_payments': '50000',
      'rejected_debts': '10000',
      'rejected_payments': '12000',
      'pending_count': '1',
      'rejected_count': '1',
    });

void main() {
  late AppState state;
  late CustomerModel customer;
  late MockClient api;
  late List<Uri> statementReads;

  setUp(() {
    statementReads = [];
    api = MockClient((request) async {
      statementReads.add(request.url);
      return http.Response(
        jsonEncode({
          'items': [],
          'opening_balance': '0',
          'approved_debts': '1',
          'approved_payments': '0',
          'pending_debts': '0',
          'pending_payments': '0',
          'closing_balance': '1',
          'contact': {'relationship_status': 'approved'},
          'next_cursor': null,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    state = AppState()
      ..financialSubject = 'merchant-test'
      ..financialGateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://example.test/'),
        client: api,
        accessToken: () async => 'test',
      );
    final d = DateTime.utc(2026, 12, 9);
    customer = CustomerModel(
      id: 'contact-a',
      name: 'العميل الأول للاختبار',
      phone: '700000000',
      primaryCurrency: CurrencyCode.yer,
      createdAt: d,
      updatedAt: d,
    );
    state.customers.value = [customer];
    state.financialTotals.value = {
      '*': [
        totals('YER', '1540', '20'),
        totals('SAR', '48.10', '0'),
        totals('USD', '10', '12'),
      ],
      customer.id: [
        totals('YER', '200', '50'),
        totals('SAR', '27', '0'),
        totals('USD', '5', '0'),
      ],
    };
  });

  tearDown(() {
    state.dispose();
    api.close();
  });

  Finder currency(String prefix, String code, String value) => find.descendant(
        of: find.byKey(ValueKey('${prefix}_$code')),
        matching: find.text(value),
      );

  void mobileViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 1350);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets(
      'three store totals above clients use approved net only, and a name opens its account',
      (tester) async {
    mobileViewport(tester);
    CustomerModel? opened;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
          body: MerchantCustomersTab(
        state: state,
        merchantId: 'merchant-test',
        initialCurrency: null,
        onCustomerTap: (customer, _) => opened = customer,
      )),
    ));
    final header = find.byKey(const Key('customers_balance_header'));
    final name = find.text(customer.name);
    expect(tester.getTopLeft(header).dy, lessThan(tester.getTopLeft(name).dy));
    expect(currency('customers_total', 'yer', '1,520'), findsOneWidget);
    expect(currency('customers_total', 'sar', '48.1'), findsOneWidget);
    expect(currency('customers_total', 'usd', '-2'), findsOneWidget);
    expect(find.text('الأرصدة حسب حالة العميل'), findsNothing);
    await tester.tap(name);
    expect(opened?.id, customer.id);
    await tester.enterText(
        find.byKey(const Key('customers_search')), 'لا يطابق');
    await tester.pump();
    expect(currency('customers_total', 'yer', '1,520'), findsOneWidget);
    expect(find.text(customer.name), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('customers stay one row per account and separate currencies at large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 1150);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.build(dark: true, pink: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(2)),
        child: Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
      home: Scaffold(body: MerchantCustomersTab(
        state: state, merchantId: 'merchant-test', initialCurrency: null,
      )),
    ));
    final name = find.text(customer.name);
    await tester.scrollUntilVisible(name, 100, scrollable: find.byType(Scrollable).first);
    expect(name, findsOneWidget);
    for (final (code, amount) in [('yer', '150 YER'), ('sar', '27 SAR'), ('usd', '5 USD')]) {
      expect(currency('customer_currency_${customer.id}', code, amount), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'account shows all live approved balances, independent of the statement currency',
      (tester) async {
    mobileViewport(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
          body: CustomerDetailsScreen(
        state: state,
        merchantId: 'merchant-test',
        customer: customer,
        onBack: () {},
      )),
    ));
    await tester.pumpAndSettle();
    expect(currency('statement_currency', 'yer', '150'), findsOneWidget);
    expect(currency('statement_currency', 'sar', '27'), findsOneWidget);
    expect(currency('statement_currency', 'usd', '5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('statement_currency_sar')));
    await tester.pumpAndSettle();
    expect(statementReads.last.queryParameters['currency'], 'SAR');
    state.financialTotals.value = {
      ...state.financialTotals.value,
      customer.id: [totals('YER', '200', '50'), totals('SAR', '27', '9')],
    };
    await tester.pump();
    expect(currency('statement_currency', 'yer', '150'), findsOneWidget);
    expect(currency('statement_currency', 'sar', '18'), findsOneWidget);
    expect(currency('statement_currency', 'usd', '—'), findsOneWidget);
    expect(currency('statement_currency', 'usd', '0'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('three currency strips fit a 320px viewport with large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
          body: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: MerchantCurrencyBalanceStrip(
          balances: {
            for (final value in state.financialTotals.value['*']!)
              value.currency: value.balance,
          },
          keyPrefix: 'narrow',
        ),
      )),
    ));
    for (final currency in CurrencyCode.values) {
      final tile = find.byKey(ValueKey('narrow_${currency.name}'));
      expect(tile, findsOneWidget);
      expect(tester.getRect(tile).right, lessThanOrEqualTo(320));
    }
    expect(tester.takeException(), isNull);
  });
}
