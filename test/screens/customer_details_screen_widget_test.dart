import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/screens/customer_details_screen.dart';
import 'package:qat_link/screens/customers_screen.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/theme/app_colors.dart';

void main() {
  late AppState state;
  final today = DateTime.now();
  final client = CustomerModel(
    id: 'c1', name: 'محمد أحمد', phone: '777 123 456',
    primaryCurrency: CurrencyCode.yer,
    createdAt: DateTime(today.year, 1, 2),
    updatedAt: DateTime(today.year, 1, 3),
    profileData: const {'address': 'صنعاء'},
  );

  setUp(() {
    state = AppState();
    state.addCustomer(client);
    state.requestRelationship(
      id: 'r1', merchantId: 'm1', customerId: 'c1',
      actorId: 'm1', actorRole: ParticipantRole.merchant,
      createdAt: today,
    );
    state.decideRelationship(
      relationshipId: 'r1', actorId: 'c1',
      actorRole: ParticipantRole.customer,
      decision: ApprovalDecision.approved,
      decidedAt: today,
    );
  });

  tearDown(() => state.dispose());

  testWidgets('merchant sees a persistent invite until the server verifies registration',
      (tester) async {
    final api = MockClient((_) async => http.Response('{}', 503));
    addTearDown(api.close);
    state.financialGateway = Fin08HttpClaimsGateway(
      baseUri: Uri.parse('https://fixture.example'),
      client: api,
      accessToken: () async => 'fixture',
    );
    state.financialSubject = 'm1';
    state.relationships.value = [];
    final outside = client.copyWith(profileData: const {
      'source':'financial_server', 'registered':false, 'registration_checked':true,
    });
    state.customers.value = [outside];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: CustomerDetailsScreen(
        state: state, merchantId: 'm1', customer: outside, onBack: () {},
      )),
    ));
    await tester.pumpAndSettle();
    expect(find.text('العميل لم يسجّل في مقوتي بهذا الرقم حتى الآن'), findsOneWidget);
    expect(find.byKey(const Key('customer_details_invite')), findsOneWidget);
    expect(find.byKey(const Key('customer_details_call')), findsOneWidget);
    state.customers.value = [outside.copyWith(profileData: const {
      'source':'financial_server', 'registered':true, 'registration_checked':true,
    })];
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('customer_invite_status')), findsNothing);
  });

  testWidgets('customer card opens full details instead of old mini sheet',
      (tester) async {
    var opened = false;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: MerchantCustomersTab(
          state: state, merchantId: 'm1',
          onCustomerTap: (customer, currency) {
            opened = true;
          },
        ),
      ),
    ));
    await tester.ensureVisible(find.byKey(const Key('customer_c1_yer')));
    await tester.tap(find.byKey(const Key('customer_c1_yer')));
    await tester.pump();
    expect(opened, true);
  });

  testWidgets('detail view shows profile, period, currencies and statement',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: CustomerDetailsScreen(
          state: state,
          merchantId: 'm1',
          customer: client,
          onBack: () {},
        ),
      ),
    ));
    expect(find.text('بيانات العميل وحركته'), findsOneWidget);
    expect(find.text('محمد أحمد'), findsOneWidget);
    expect(find.text('صنعاء'), findsOneWidget);
    expect(find.text('فترة كشف الحساب'), findsOneWidget);
    expect(find.byKey(const Key('statement_currency_yer')), findsOneWidget);
    expect(find.byKey(const Key('customer_avatar_picker')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('الملخص المالي'), 170,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('الرصيد الختامي المعتمد'), findsOneWidget);
    expect(state.movements.value, isEmpty);
  });

  for (final (dark, pink, scale) in [(false, false, 1.0), (true, true, 2.0)]) {
    testWidgets('tinted profile and five RTL columns fit 320 at scale $scale',
        (tester) async {
      tester.view.physicalSize = const Size(320, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const detail = 'بيان طويل لحركة الاختبار الاصطناعية يبقى ظاهرًا عند التفاف أكثر من سطر';
      state.movements.value = [
        MovementModel(
          id: 'sample-statement-row',
          relationshipId: 'r1',
          merchantId: 'm1',
          customerId: 'c1',
          type: MovementType.payment,
          currency: CurrencyCode.yer,
          amount: Decimal.parse('123456789012.0001'),
          description: detail,
          createdBy: 'm1',
          createdByRole: ParticipantRole.merchant,
          createdAt: today,
          approvals: const [],
          statusOverride: MovementStatus.pending,
        ),
      ];
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.build(dark: dark, pink: pink),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: CustomerDetailsScreen(
            state: state, merchantId: 'm1', customer: client, onBack: () {},
          ),
        ),
      ));
      final profile = find.byKey(const Key('customer_profile_card'));
      await tester.scrollUntilVisible(profile, 80, scrollable: find.byType(Scrollable).first);
      final palette = tester.element(profile).colors;
      final decoration = tester.widget<Container>(profile).decoration! as BoxDecoration;
      expect(decoration.color, palette.pale);
      expect(decoration.color, isNot(palette.card));

      final table = find.byKey(const Key('customer_statement_table'));
      await tester.scrollUntilVisible(table, 140, scrollable: find.byType(Scrollable).first);
      final tableRect = tester.getRect(table);
      expect(tableRect.left, greaterThanOrEqualTo(0));
      expect(tableRect.right, lessThanOrEqualTo(320));
      expect(find.descendant(of: table, matching: find.byType(Scrollable)), findsNothing);
      double lastX = double.infinity;
      for (final (column, title) in [
        ('date', 'التاريخ'), ('description', 'البيان'), ('amount', 'المبلغ'),
        ('status', 'الحالة'), ('type', 'النوع'),
      ]) {
        final header = find.byKey(ValueKey('statement_column_$column'));
        expect(tester.widget<Text>(header).data, title);
        final x = tester.getCenter(header).dx;
        expect(x, lessThan(lastX));
        lastX = x;
      }
      final text = tester.widget<Text>(find.descendant(of: table, matching: find.text(detail)));
      expect(text.maxLines, isNull);
      expect(find.descendant(of: table, matching: find.text('123,456,789,012.0001 YER')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a relationship that loses approval hides all private data',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: CustomerDetailsScreen(
          state: state, merchantId: 'wrong-merchant',
          customer: client, onBack: () {},
        ),
      ),
    ));
    expect(find.textContaining('غير متاحة لعدم وجود علاقة'), findsOneWidget);
    expect(find.text('محمد أحمد'), findsNothing);
    expect(find.text('الملخص المالي'), findsNothing);
  });

  testWidgets('detail page back button invokes navigation callback',
      (tester) async {
    var pressed = false;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: CustomerDetailsScreen(
          state: state, merchantId: 'm1',
          customer: client, onBack: () => pressed = true,
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('customer_details_back')));
    expect(pressed, true);
  });
}
