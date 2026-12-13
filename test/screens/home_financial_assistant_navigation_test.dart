import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/models/merchant_pending_models.dart';
import 'package:qat_link/screens/home_screen.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/services/fin15_amendment_gateway.dart';
import 'package:qat_link/theme/app_theme.dart';

void main() {
  testWidgets('merchant home opens the financial assistant screen',
      (tester) async {
    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: HomeScreen(state: state)),
    ));

    await tester.scrollUntilVisible(
      find.text('المساعد المالي الذكي'),
      240,
      scrollable: find
          .byWidgetPredicate((widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down)
          .first,
    );
    await tester.ensureVisible(find.text('المساعد المالي الذكي'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('المساعد المالي الذكي'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('merchant_financial_assistant_screen')),
        findsOneWidget);
  });

  testWidgets('merchant home shows private claims awaiting approval',
      (tester) async {
    final state = AppState();
    addTearDown(state.dispose);
    final createdAt = DateTime(2026, 11, 25, 10);
    state.addMerchantContact(MerchantPendingContact(
      id: 'contact-1',
      merchantId: 'merchant-1',
      name: 'عميل معلق',
      phone: '+967700000000',
      createdAt: createdAt,
    ));
    state.addMerchantPendingDebt(MerchantPendingDebt(
      id: 'debt-1',
      merchantId: 'merchant-1',
      contactId: 'contact-1',
      amount: Decimal.parse('500'),
      currency: CurrencyCode.sar,
      createdAt: createdAt,
    ));
    state.addMerchantPendingPayment(MerchantPendingPayment(
      id: 'payment-1',
      merchantId: 'merchant-1',
      contactId: 'contact-1',
      amount: Decimal.parse('100'),
      currency: CurrencyCode.sar,
      createdAt: createdAt,
    ));

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: HomeScreen(state: state)),
    ));

    await tester.scrollUntilVisible(
      find.text('تسديد خاص — بانتظار العميل'),
      80,
      scrollable: find
          .byWidgetPredicate((widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down)
          .first,
    );

    expect(find.text('عميل معلق'), findsNWidgets(2));
    expect(find.text('دين خاص — بانتظار العميل'), findsOneWidget);
    expect(find.text('تسديد خاص — بانتظار العميل'), findsOneWidget);
    expect(find.text('عالقة'), findsNWidgets(2));
    expect(find.byKey(const Key('home_show_all_waiting')), findsOneWidget);
  });

  testWidgets('merchant home separates merchant and customer pending actions',
      (tester) async {
    final state = AppState();
    addTearDown(state.dispose);
    final createdAt = DateTime(2026, 11, 25, 10);
    final customer = CustomerModel(
      id: 'customer-1',
      name: 'عميل اختبار',
      phone: '+967700000001',
      primaryCurrency: CurrencyCode.sar,
      createdAt: createdAt,
      updatedAt: createdAt,
    );
    state.customers.value = [customer];
    state.relationships.value = [
      RelationshipModel(
        id: 'incoming-rel',
        merchantId: 'merchant-1',
        customerId: customer.id,
        createdBy: customer.id,
        createdByRole: ParticipantRole.customer,
        createdAt: createdAt,
        approvals: const [],
        statusOverride: RelationshipStatus.pending,
      ),
      RelationshipModel(
        id: 'outgoing-rel',
        merchantId: 'merchant-1',
        customerId: customer.id,
        createdBy: 'merchant-1',
        createdByRole: ParticipantRole.merchant,
        createdAt: createdAt,
        approvals: const [],
        statusOverride: RelationshipStatus.pending,
      ),
      RelationshipModel(
        id: 'approved-rel',
        merchantId: 'merchant-1',
        customerId: customer.id,
        createdBy: 'merchant-1',
        createdByRole: ParticipantRole.merchant,
        createdAt: createdAt,
        approvals: const [],
        statusOverride: RelationshipStatus.approved,
      ),
    ];
    state.movements.value = [
      MovementModel(
        id: 'customer-movement',
        relationshipId: 'approved-rel',
        customerId: customer.id,
        merchantId: 'merchant-1',
        amount: Decimal.parse('250'),
        currency: CurrencyCode.sar,
        type: MovementType.debt,
        createdBy: customer.id,
        createdByRole: ParticipantRole.customer,
        createdAt: createdAt,
        approvals: [
          ApprovalRecord(
            actorId: customer.id,
            role: ParticipantRole.customer,
            decision: ApprovalDecision.declared,
            decidedAt: createdAt,
          ),
        ],
        statusOverride: MovementStatus.pending,
      ),
    ];
    final amendment = Fin15Amendment(
      id: 'amend-1',
      status: 'pending',
      oldAmount: Decimal.parse('250'),
      proposedAmount: Decimal.parse('300'),
      currency: CurrencyCode.sar,
      reason: 'تصحيح المبلغ',
      createdAt: createdAt,
      originalOperationId: 'customer-movement',
      customerName: customer.name,
    );

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: HomeScreen(
          state: state,
          pendingAmendments: [amendment],
          onOpenAmendments: () {},
        ),
      ),
    ));

    await tester.scrollUntilVisible(
      find.text('تحتاج إلى مراجعتك'),
      80,
      scrollable: find
          .byWidgetPredicate((widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down)
          .first,
    );
    expect(find.byKey(const Key('home_show_all_actions')), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('طلب من العميل: إضافة دين'),
      80,
      scrollable: find
          .byWidgetPredicate((widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down)
          .first,
    );
    expect(
        find.byKey(const Key('home_review_customer-movement')), findsOneWidget);

    await tester.scrollUntilVisible(
      find.textContaining('طلب تعديل دين:'),
      80,
      scrollable: find
          .byWidgetPredicate((widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down)
          .first,
    );
    expect(
        find.byKey(const Key('home_review_amendment_amend-1')), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('في انتظار موافقة العملاء'),
      80,
      scrollable: find
          .byWidgetPredicate((widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down)
          .first,
    );

    await tester.scrollUntilVisible(
      find.text('طلب ارتباط جديد — يحتاج قرارك'),
      80,
      scrollable: find
          .byWidgetPredicate((widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down)
          .first,
    );
    expect(find.byKey(const Key('home_review_relationship_incoming-rel')),
        findsOneWidget);

    expect(find.text('طلب ارتباط — بانتظار العميل'), findsOneWidget);
    expect(find.text('عالقة'), findsWidgets);
    expect(find.byKey(const Key('home_show_all_waiting')), findsOneWidget);
  });

  testWidgets('merchant home shows latest five waiting items and show all',
      (tester) async {
    final state = AppState();
    addTearDown(state.dispose);
    for (var i = 0; i < 6; i++) {
      final createdAt = DateTime(2026, 11, 20 + i);
      state.addMerchantContact(MerchantPendingContact(
        id: 'contact-$i',
        merchantId: 'merchant-1',
        name: 'عميل $i',
        phone: '+96770000000$i',
        createdAt: createdAt,
      ));
      state.addMerchantPendingPayment(MerchantPendingPayment(
        id: 'payment-$i',
        merchantId: 'merchant-1',
        contactId: 'contact-$i',
        amount: Decimal.parse('${100 + i}'),
        currency: CurrencyCode.sar,
        createdAt: createdAt,
      ));
    }

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: HomeScreen(state: state)),
    ));

    await tester.scrollUntilVisible(
      find.text('في انتظار موافقة العملاء'),
      80,
      scrollable: find
          .byWidgetPredicate((widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down)
          .first,
    );
    await tester.scrollUntilVisible(
      find.text('عميل 5'), 80, scrollable: find.byWidgetPredicate(
        (widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('عميل 5'), findsOneWidget);
    expect(find.text('عميل 4'), findsOneWidget);
    expect(find.text('عميل 3'), findsOneWidget);
    expect(find.text('عميل 0'), findsNothing);
    expect(find.text('عالقة'), findsNWidgets(5));

    await tester.scrollUntilVisible(
      find.byKey(const Key('home_show_all_waiting')), -80,
      scrollable: find.byWidgetPredicate(
        (widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_show_all_waiting')));
    await tester.pumpAndSettle();

    expect(find.text('مركز الموافقات'), findsOneWidget);
    expect(find.text('مطالبات خاصة بانتظار العميل'), findsOneWidget);
    expect(find.text('لا توجد عمليات بانتظار العميل'), findsNothing);
  });
}
