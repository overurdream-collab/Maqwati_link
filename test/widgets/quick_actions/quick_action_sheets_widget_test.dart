import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/models/merchant_pending_models.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/widgets/quick_actions/quick_actions_sheet.dart';

void main() {
  late AppState state;
  final now = DateTime(2026, 11, 15);

  setUp(() {
    state = AppState();
    state.addCustomer(CustomerModel(
      id: 'c1', name: 'محمد أحمد',
      phone: '777 123 456', primaryCurrency: CurrencyCode.yer,
      createdAt: now, updatedAt: now,
    ));
    state.addCustomer(CustomerModel(
      id: 'c2', name: 'عميل معلق',
      phone: '733 111 222', primaryCurrency: CurrencyCode.sar,
      createdAt: now, updatedAt: now,
    ));
    state.requestRelationship(
      id: 'r1', merchantId: 'm1', customerId: 'c1',
      actorId: 'm1', actorRole: ParticipantRole.merchant,
      createdAt: now,
    );
    state.decideRelationship(
      relationshipId: 'r1', actorId: 'c1',
      actorRole: ParticipantRole.customer,
      decision: ApprovalDecision.approved,
      decidedAt: now.add(const Duration(minutes: 1)),
    );
    state.requestRelationship(
      id: 'r2', merchantId: 'm1', customerId: 'c2',
      actorId: 'm1', actorRole: ParticipantRole.merchant,
      createdAt: now,
    );
  });
  tearDown(() => state.dispose());

  Future<void> pumpSheet(
    WidgetTester tester,
    MovementType type, {
    String? merchantId = 'm1',
  }) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: Builder(
        builder: (context) => Center(
          child: FilledButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => MovementEntrySheet(
                state: state, type: type, merchantId: merchantId,
              ),
            ),
            child: const Text('فتح النموذج'),
          ),
        ),
      )),
    ));
    await tester.tap(find.text('فتح النموذج'));
    await tester.pumpAndSettle();
  }

  testWidgets('the quick action menu has exactly four configured options',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: Builder(
        builder: (context) => FilledButton(
          child: const Text('فتح الإضافة'),
          onPressed: () => showModalBottomSheet<QuickActionKind>(
            context: context, builder: (_) => const QuickActionsSheet(),
          ),
        ),
      )),
    ));
    await tester.tap(find.text('فتح الإضافة'));
    await tester.pumpAndSettle();
    expect(find.text('إضافة سريعة'), findsOneWidget);
    expect(find.text('تسجيل عميل جديد'), findsOneWidget);
    expect(find.text('مسح الباركود'), findsOneWidget);
    expect(find.text('تسجيل دين'), findsOneWidget);
    expect(find.text('استلام مبلغ'), findsOneWidget);
  });

  testWidgets('four cards keep RTL two-row order and scroll on a small large-text screen', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark,
      home: MediaQuery(data: const MediaQueryData(size: Size(320, 568), textScaler: TextScaler.linear(1.6)),
        child: const Scaffold(body: Align(alignment: Alignment.bottomCenter, child: QuickActionsSheet())))));
    await tester.pumpAndSettle();
    final debt = find.byKey(const Key('quick_action_addDebt'));
    final payment = find.byKey(const Key('quick_action_addAmount'));
    final customer = find.byKey(const Key('quick_action_addCustomer'));
    final qr = find.byKey(const Key('quick_action_scanCustomerCode'));
    expect(tester.getCenter(debt).dx, greaterThan(tester.getCenter(payment).dx));
    expect(tester.getCenter(debt).dy, tester.getCenter(payment).dy);
    expect(tester.getCenter(customer).dy, lessThan(tester.getCenter(debt).dy));
    expect(tester.getCenter(customer).dy, tester.getCenter(qr).dy);
    expect(tester.getCenter(customer).dx, greaterThan(tester.getCenter(qr).dx));
    for (final tile in [customer, qr, debt, payment]) {
      expect(tester.getSize(tile).height, greaterThanOrEqualTo(48));
      expect(tester.widget<InkWell>(tile).customBorder, isA<StadiumBorder>());
    }
    await tester.ensureVisible(qr);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new debt requires selecting approved customer from the list',
      (tester) async {
    await pumpSheet(tester, MovementType.debt);
    expect(find.text('تسجيل دين جديد (آجل)'), findsOneWidget);
    expect(find.byKey(const Key('movement_select_customer')), findsOneWidget);
    await tester.tap(find.byKey(const Key('movement_select_customer')));
    await tester.pumpAndSettle();
    expect(find.text('محمد أحمد'), findsOneWidget);
    expect(find.text('عميل معلق'), findsNothing);
    await tester.tap(find.byKey(const Key('picker_customer_c1')));
    await tester.pumpAndSettle();
    expect(find.text('محمد أحمد'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('movement_amount')), '1500');
    await tester.ensureVisible(find.byKey(const Key('movement_save')));
    await tester.tap(find.byKey(const Key('movement_save')));
    await tester.pump();
    expect(state.movements.value, isEmpty);
    expect(find.textContaining('لم تُحفظ العملية'), findsWidgets);
  });

  testWidgets('payment uses the same approved-customer picker and workflow',
      (tester) async {
    await pumpSheet(tester, MovementType.payment);
    expect(find.text('إضافة مبلغ (تسديد)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('movement_select_customer')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('customer_picker_search')), '777123456');
    await tester.pump();
    expect(find.text('محمد أحمد'), findsOneWidget);
    expect(find.text('عميل معلق'), findsNothing);
    await tester.tap(find.byKey(const Key('picker_customer_c1')));
    await tester.pumpAndSettle();
    expect(find.text('محمد أحمد'), findsOneWidget);
    expect(state.movements.value, isEmpty);
  });

  testWidgets('without merchant identity, no customers are exposed',
      (tester) async {
    await pumpSheet(tester, MovementType.debt, merchantId: null);
    await tester.tap(find.byKey(const Key('movement_select_customer')));
    await tester.pumpAndSettle();
    expect(find.textContaining('لا يوجد عملاء مرتبطون'), findsOneWidget);
    expect(find.text('محمد أحمد'), findsNothing);
  });
  testWidgets('ambiguous comma decimal input is rejected rather than reinterpreted',
      (tester) async {
    await pumpSheet(tester, MovementType.payment);
    await tester.tap(find.byKey(const Key('movement_select_customer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('picker_customer_c1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('movement_amount')), '1,5');
    await tester.ensureVisible(find.byKey(const Key('movement_save')));
    await tester.tap(find.byKey(const Key('movement_save')));
    await tester.pump();
    expect(find.textContaining('بمنزلتين عشريتين'), findsOneWidget);
    expect(state.movements.value, isEmpty);
  });


  testWidgets('unregistered merchant contact can receive a private pending debt',
      (tester) async {
    state.addMerchantContact(MerchantPendingContact(
      id:'contact-1',merchantId:'m1',name:'عميل غير مشترك',
      phone:'771123456',createdAt:now,
    ));
    await pumpSheet(tester,MovementType.debt);
    await tester.tap(find.byKey(const Key('movement_select_pending_contact')));
    await tester.pumpAndSettle();
    expect(find.text('عميل غير مشترك'),findsOneWidget);
    await tester.tap(find.byKey(const Key('pending_contact_contact-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('movement_amount')),'7500.25');
    await tester.ensureVisible(find.byKey(const Key('movement_save')));
    await tester.tap(find.byKey(const Key('movement_save')));
    await tester.pumpAndSettle();
    expect(state.merchantPendingDebts.value,hasLength(1));
    expect(state.merchantPendingDebts.value.single.contactId,'contact-1');
    expect(state.merchantPendingDebts.value.single.amount.toString(),'7500.25');
    expect(state.movements.value,isEmpty);
  });

  testWidgets('unapproved merchant contacts cannot be selected for payments',
      (tester) async {
    state.addMerchantContact(MerchantPendingContact(
      id:'contact-2',merchantId:'m1',name:'غير مشترك',
      phone:'771123456',createdAt:now,
    ));
    await pumpSheet(tester,MovementType.payment);
    expect(find.byKey(const Key('movement_select_pending_contact')),
      findsNothing);
    expect(state.merchantPendingDebts.value,isEmpty);
  });

  testWidgets('pending contact selector never exposes another merchant',
      (tester) async {
    state.addMerchantContact(MerchantPendingContact(
      id:'m2-contact',merchantId:'m2',name:'عميل تاجر ثان',
      phone:'771123456',createdAt:now,
    ));
    await pumpSheet(tester,MovementType.debt);
    await tester.tap(find.byKey(const Key('movement_select_pending_contact')));
    await tester.pumpAndSettle();
    expect(find.text('عميل تاجر ثان'),findsNothing);
    expect(find.textContaining('لا يوجد عميل مطابق'),findsOneWidget);
  });

}
