import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/screens/merchant_bookings_screen.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/widgets/merchant_space/merchant_space_models.dart';

void main() {
  late AppState state;
  setUp(() => state = AppState());
  tearDown(() => state.dispose());

  testWidgets('dedicated booking screen includes share, sales and debt preview',
      (tester) async {
    final day = DateTime(2026, 11, 15);
    final bookings = [
      ReservationDraft(
        id: 'b1', customerName: 'خالد علي', phone: '771234567',
        item: 'قات حاشدي', bundles: 3, pickupTime: '12:30',
        day: day, createdAt: day, status: ReservationStatus.collected,
        unitPrice: Decimal.parse('1500'), settlement: BookingSettlement.unpaid,
        currency: CurrencyCode.yer,
      ),
    ];
    var back = false;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: MerchantBookingsScreen(
        state: state, bookings: bookings,
        day: day, storeName: 'متجر التاجر',
        onDayChanged: (_) {}, onAddBooking: () {},
        onUpdateBooking: (_, __) {},
        onBack: () => back = true,
      )),
    ));
    expect(find.text('إدارة الحجوزات'), findsOneWidget);
    expect(find.byKey(const Key('workers_share_pdf')), findsOneWidget);
    expect(find.byKey(const Key('workers_print_pdf')), findsOneWidget);
    await tester.scrollUntilVisible(find.text('ديون اليوم'), 210,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('ديون اليوم'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('bookings_select_b1')), 220,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('bookings_select_b1')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('bookings_batch_debt')));
    await tester.tap(find.byKey(const Key('bookings_batch_debt')));
    await tester.pumpAndSettle();
    expect(find.text('مراجعة التحويل الجماعي إلى ديون'), findsOneWidget);
    expect(find.textContaining('غير متوفرة'), findsWidgets);
    expect(state.movements.value, isEmpty);
    await tester.tap(find.byKey(const Key('booking_batch_close')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Scrollable).first,
        const Offset(0, 2500));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('bookings_back_to_space')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('bookings_back_to_space')));
    expect(back, true);
  });
  testWidgets('merchant selects all bookings or a specific person without creating debts',
      (tester) async {
    final date = DateTime(2026, 11, 15);
    final data = [
      for (final id in ['a', 'b'])
        ReservationDraft(
          id: id, merchantId: 'merchant1', customerId: id,
          customerName: 'عميل $id', phone: '771234567',
          item: 'قات حاشدي', bundles: 2,
          pickupTime: '11:00', day: date, createdAt: date,
          status: ReservationStatus.collected,
          unitPrice: Decimal.parse('1000'),
          settlement: BookingSettlement.unpaid,
        ),
    ];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: MerchantBookingsScreen(
        state: state, bookings: data, day: date, storeName: 'متجري',
        merchantId: 'merchant1', onDayChanged: (_) {},
        onAddBooking: () {}, onUpdateBooking: (_, __) {},
        onBack: () {},
      )),
    ));
    await tester.scrollUntilVisible(
      find.byKey(const Key('bookings_select_all')), 260,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('bookings_select_all')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('bookings_batch_debt')));
    expect(find.text('مراجعة طلب تحويل 2 حجز إلى ديون'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('bookings_clear_selection')));
    await tester.tap(find.byKey(const Key('bookings_clear_selection')));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byKey(const Key('bookings_select_a')), 220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('bookings_select_a')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('bookings_batch_debt')));
    expect(find.text('مراجعة طلب تحويل 1 حجز إلى ديون'), findsOneWidget);
    expect(state.movements.value, isEmpty);
  });


  testWidgets('live actions approve only customer requests and deliver only checked eligible rows',
      (tester) async {
    final day = DateTime(2026, 11, 15);
    ReservationDraft row(String id, ParticipantRole role, ReservationStatus status) =>
        ReservationDraft(
          id: id, customerName: 'عميل $id', phone: '771234567',
          item: 'صنف', bundles: 2, pickupTime: '11:00', day: day,
          createdAt: day, status: status, createdByRole: role,
        );
    final calls = <(MerchantBookingAction, List<String>)>[];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: MerchantBookingsScreen(
        state: state, day: day, storeName: 'متجر',
        bookings: [
          row('customer', ParticipantRole.customer, ReservationStatus.awaitingConfirmation),
          row('merchant', ParticipantRole.merchant, ReservationStatus.awaitingConfirmation),
          row('ready', ParticipantRole.merchant, ReservationStatus.ready),
        ],
        onDayChanged: (_) {}, onAddBooking: (){}, onBack: (){},
        onUpdateBooking: (_, __){},
        onModifyBookings: (action, ids, _) async => calls.add((action, ids)),
      )),
    ));
    Future<void> tap(Finder finder) async {
      await tester.scrollUntilVisible(finder, 170, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    await tap(find.text('اعتماد الكل (1)'));
    expect(calls.single.$1, MerchantBookingAction.approve);
    expect(calls.single.$2, ['customer']);
    expect(find.byKey(const Key('bookings_batch_debt')), findsNothing);
    await tap(find.byKey(const Key('bookings_select_ready')));
    final deliver = find.text('تسليم المحدد (1)');
    await tester.ensureVisible(deliver);
    await tester.pumpAndSettle();
    await tester.tap(deliver);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls.length, 1, reason: 'opening the review must not mark delivery');
    await tester.tap(find.widgetWithText(FilledButton, 'تأكيد التسليم'));
    await tester.pumpAndSettle();
    expect(calls.last.$1, MerchantBookingAction.deliver);
    expect(calls.last.$2, ['ready']);
    expect(state.movements.value, isEmpty);
  });
}
