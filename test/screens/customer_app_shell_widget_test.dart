import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/screens/customer_app_shell.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/theme/app_theme.dart';

void main() {
  testWidgets('customer preview exposes the five customer destinations but no private account data',
      (tester) async {
    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CustomerAppShell(
        isDark: false,
        onToggleTheme: () {},
        customerId: 'unverified-id',
        state: state,
      ),
    ));

    expect(find.textContaining('معاينة واجهات العميل'), findsOneWidget);
    expect(find.byKey(const Key('customer_nav_0')), findsOneWidget);
    expect(find.byKey(const Key('customer_nav_1')), findsOneWidget);
    expect(find.byKey(const Key('customer_nav_2')), findsOneWidget);
    expect(find.byKey(const Key('customer_nav_3')), findsOneWidget);
    expect(find.byKey(const Key('customer_nav_4')), findsOneWidget);
    expect(find.textContaining('لا تعرض بيانات أو أرصدة حقيقية'), findsOneWidget,
        reason: 'An unverified preview must not reveal private account balances.');

    await tester.tap(find.byKey(const Key('customer_nav_1')));
    await tester.pumpAndSettle();
    expect(find.text('سجل الحركة'), findsOneWidget);
    expect(find.text('سجل الحساب خاص'), findsOneWidget);

    await tester.tap(find.byKey(const Key('customer_nav_3')));
    await tester.pumpAndSettle();
    expect(find.text('التجار وحساباتك'), findsOneWidget);
    expect(find.text('قائمة التجار خاصة'), findsOneWidget);
  });

  testWidgets('customer balances include approved operations per currency only',
      (tester) async {
    tester.view.physicalSize = const Size(390, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = AppState();
    addTearDown(state.dispose);
    final date = DateTime(2026, 11, 17);
    state.addCustomer(CustomerModel(
      id: 'customer-1',
      name: 'عميل اختباري',
      phone: '777123456',
      primaryCurrency: CurrencyCode.yer,
      createdAt: date,
      updatedAt: date,
    ));
    state.requestRelationship(
      id: 'relation-1',
      merchantId: 'merchant-1',
      customerId: 'customer-1',
      actorId: 'merchant-1',
      actorRole: ParticipantRole.merchant,
      createdAt: date,
    );
    state.decideRelationship(
      relationshipId: 'relation-1',
      actorId: 'customer-1',
      actorRole: ParticipantRole.customer,
      decision: ApprovalDecision.approved,
      decidedAt: date.add(const Duration(minutes: 1)),
    );
    state.requestRelationship(
      id: 'relation-pending',
      merchantId: 'merchant-2',
      customerId: 'customer-1',
      actorId: 'merchant-2',
      actorRole: ParticipantRole.merchant,
      createdAt: date,
    );

    void addMovement({
      required String id,
      String relationshipId = 'relation-1',
      String merchantId = 'merchant-1',
      required String amount,
      required CurrencyCode currency,
      required MovementType type,
      required MovementStatus status,
    }) {
      final approvals = <ApprovalRecord>[
        ApprovalRecord(
          actorId: merchantId,
          role: ParticipantRole.merchant,
          decision: ApprovalDecision.declared,
          decidedAt: date,
        ),
        if (status != MovementStatus.pending)
          ApprovalRecord(
            actorId: 'customer-1',
            role: ParticipantRole.customer,
            decision: status == MovementStatus.approved
                ? ApprovalDecision.approved
                : ApprovalDecision.rejected,
            decidedAt: date.add(const Duration(minutes: 2)),
          ),
      ];
      state.movements.value = [...state.movements.value, MovementModel(
        id: id,
        relationshipId: relationshipId,
        customerId: 'customer-1',
        merchantId: merchantId,
        amount: Decimal.parse(amount),
        currency: currency,
        type: type,
        createdBy: merchantId,
        createdByRole: ParticipantRole.merchant,
        createdAt: date,
        approvals: approvals,
      )];
    }

    addMovement(id: 'yer-debt', amount: '1000', currency: CurrencyCode.yer,
        type: MovementType.debt, status: MovementStatus.approved);
    addMovement(id: 'yer-payment', amount: '300', currency: CurrencyCode.yer,
        type: MovementType.payment, status: MovementStatus.approved);
    addMovement(id: 'sar-debt', amount: '200', currency: CurrencyCode.sar,
        type: MovementType.debt, status: MovementStatus.approved);
    addMovement(id: 'sar-payment', amount: '50', currency: CurrencyCode.sar,
        type: MovementType.payment, status: MovementStatus.approved);
    addMovement(id: 'usd-debt', amount: '5', currency: CurrencyCode.usd,
        type: MovementType.debt, status: MovementStatus.approved);
    addMovement(id: 'yer-pending', amount: '90', currency: CurrencyCode.yer,
        type: MovementType.debt, status: MovementStatus.pending);
    addMovement(id: 'unlinked-pending', relationshipId: 'relation-pending',
        merchantId: 'merchant-2',
        amount: '40', currency: CurrencyCode.yer, type: MovementType.debt,
        status: MovementStatus.pending);
    addMovement(id: 'yer-rejected', amount: '700', currency: CurrencyCode.yer,
        type: MovementType.debt, status: MovementStatus.rejected);

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CustomerAppShell(
        isDark: false,
        onToggleTheme: () {},
        customerId: 'customer-1',
        verifiedSession: true,
        state: state,
        merchantNames: const {'merchant-1': 'تاجر اختباري'},
      ),
    ));

    // Swiping and direct selectors reveal the same scoped balances.
    final carousel = find.byKey(const Key('home_currency_carousel'));
    await tester.scrollUntilVisible(carousel, 120, scrollable: find.byType(Scrollable).first);
    Finder amount(String code, String value) => find.descendant(
      of: find.byKey(ValueKey('home_currency_$code')).hitTestable(),
      matching: find.text(value),
    );
    expect(amount('yer', '700'), findsOneWidget,
        reason: '1000 approved debt minus 300 approved payment; rejected debt is excluded.');
    expect(find.textContaining('المعلّق خارج الرصيد 130', findRichText: true),
        findsOneWidget,
        reason: '90 + 40 pending YER remains visible without entering the approved balance.');
    final rtl = Directionality.of(tester.element(carousel)) == TextDirection.rtl;
    await tester.drag(carousel, Offset(tester.getSize(carousel).width *
        (rtl ? .7 : -.7), 0));
    await tester.pumpAndSettle();
    expect(amount('sar', '150'), findsOneWidget);
    expect(find.textContaining('المسدد المعتمد 50', findRichText: true), findsOneWidget);
    final usdSelector = find.byKey(const Key('home_currency_select_usd'));
    await tester.ensureVisible(usdSelector);
    await tester.pumpAndSettle();
    await tester.tap(usdSelector);
    await tester.pumpAndSettle();
    expect(amount('usd', '5'), findsOneWidget);
  });

  testWidgets('discover keeps store opening and booking availability independent',
      (tester) async {
    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: CustomerDiscoverScreen(state: state, customerId: null, onOpenStore: (_) {}, stores: [
          CustomerPublicStore(
            merchantId: 'closed-booking',
            name: 'متجر مغلق يستقبل حجزاً',
            governorate: 'أمانة العاصمة',
            market: 'السوق الأول',
            isOpen: false,
            acceptsBookings: true,
          ),
          CustomerPublicStore(
            merchantId: 'open-no-booking',
            name: 'متجر مفتوح',
            governorate: 'أمانة العاصمة',
            market: 'السوق الأول',
            isOpen: true,
            acceptsBookings: false,
          ),
        ]),
      ),
    ));

    await tester.tap(find.widgetWithText(ChoiceChip, 'يستقبل حجوزات'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('public_store_closed-booking')), findsOneWidget);
    expect(find.byKey(const Key('public_store_open-no-booking')), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'مفتوح'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('public_store_closed-booking')), findsNothing);
  });
}
