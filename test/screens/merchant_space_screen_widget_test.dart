import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/storefront_models.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/screens/merchant_space_screen.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/theme/app_theme.dart';

class _FakeStorefrontGateway implements BookingGateway {
  StorefrontDraft? saved;
  bool withBooking = false;
  bool failSave = false;

  @override
  Future<BookingSettingsRecord> merchantBookingSettings() async =>
      BookingSettingsRecord(
        merchantId: 'm1',
        enabled: false,
        allDay: false,
        opensAtMinute: 480,
        closesAtMinute: 1200,
      );

  @override
  Future<BookingPage> merchantBookings({
    required String day,
    String? status,
    String? cursor,
    int limit = 50,
  }) async =>
      BookingPage(
          withBooking
              ? [
                  BookingRecord(
                    id: 'booking-1',
                    merchantId: 'm1',
                    merchantName: 'متجر الاختبار',
                    customerId: 'customer-1',
                    customerName: 'عميل الاختبار',
                    customerPhone: '',
                    item: 'طلب اختبار',
                    bundles: 2,
                    bookingDay: DateTime.parse(day),
                    pickupTime: '11:00',
                    note: null,
                    unitPrice: null,
                    currency: CurrencyCode.yer,
                    settlement: 'unknown',
                    status: 'awaiting_confirmation',
                    createdByRole: ParticipantRole.customer,
                    createdAt: DateTime.parse(day),
                    updatedAt: DateTime.parse(day),
                  ),
                ]
              : const [],
          null);

  @override
  Future<StorefrontRecord> merchantStorefront() async => StorefrontRecord(
        merchantId: 'm1',
        storeName: 'متجر الاختبار',
        governorate: 'صنعاء',
        market: 'سوق شعوب',
        locationUrl: '',
        isOpen: false,
        ads: const [],
        media: const [],
      );

  @override
  Future<StorefrontRecord> saveMerchantStorefront(StorefrontDraft draft) async {
    if (failSave) throw const Fin08ApiError('رفض الخادم تحديث المتجر.');
    saved = draft;
    return StorefrontRecord(
      merchantId: 'm1',
      storeName: draft.storeName,
      governorate: draft.governorate,
      market: draft.market,
      locationUrl: draft.locationUrl,
      isOpen: draft.isOpen,
      banner: draft.banner,
      ads: draft.ads,
      media: draft.media,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late AppState state;
  setUp(() => state = AppState());
  tearDown(() => state.dispose());

  Future<void> pumpSpace(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: MerchantSpaceTab(state: state)),
    ));
  }

  Future<void> openService(WidgetTester tester, String service) async {
    final tile = find.byKey(ValueKey('space_service_$service'));
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  Future<void> returnToGrid(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('space_back_to_grid')));
    await tester.pumpAndSettle();
  }

  testWidgets('storefront and ordered shortcuts are visible directly on the hub',
      (tester) async {
    await pumpSpace(tester);
    expect(find.text('مساحتي'), findsOneWidget);
    expect(find.text('واجهة المتجر'), findsOneWidget);
    expect(find.byKey(const Key('space_service_storefront')), findsNothing);
    expect(find.byKey(const Key('edit_store_location')), findsOneWidget);
    final toggle = tester.widget<Switch>(find.byKey(const Key('store_open_toggle')));
    expect(toggle.onChanged, isNull);
    expect(find.text('الحالة غير مؤكدة'), findsOneWidget);
    final studio = find.byKey(const Key('space_service_studio'));
    final bookings = find.byKey(const Key('space_service_bookings'));
    final notices = find.byKey(const Key('space_service_notices'));
    final ratings = find.byKey(const Key('space_service_ratings'));
    expect(tester.getTopLeft(studio).dy, tester.getTopLeft(bookings).dy);
    expect(tester.getTopLeft(studio).dy, lessThan(tester.getTopLeft(notices).dy));
    expect(tester.getTopLeft(notices).dy, tester.getTopLeft(ratings).dy);
    expect(find.byKey(const Key('booking_add_quick')), findsNothing);
  });

  Future<void> openVerified(WidgetTester tester, _FakeStorefrontGateway gateway) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: MerchantSpaceTab(
          state: state,
          merchantId: 'm1',
          bookingGateway: gateway,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('the main switch opens and closes the confirmed storefront',
      (tester) async {
    final gateway = _FakeStorefrontGateway();
    await openVerified(tester, gateway);
    expect(find.text('متجر الاختبار'), findsOneWidget);
    expect(find.text('صنعاء • سوق شعوب'), findsOneWidget);
    final toggle = find.byKey(const Key('store_open_toggle'));
    expect(find.text('مغلق'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(gateway.saved!.isOpen, isTrue);
    expect(find.text('مفتوح'), findsOneWidget);
    expect(gateway.saved!.market, 'سوق شعوب');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(gateway.saved!.isOpen, isFalse);
    expect(find.text('مغلق'), findsOneWidget);
    await tester.tap(find.byKey(const Key('edit_store_location')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('store_profile_location')), findsOneWidget);
    expect(find.text('حفظ البيانات'), findsOneWidget);
  });

  testWidgets('failed storefront update stays unconfirmed and reloads truth',
      (tester) async {
    final gateway = _FakeStorefrontGateway()..failSave = true;
    await openVerified(tester, gateway);
    await tester.tap(find.byKey(const Key('store_open_toggle')));
    await tester.pumpAndSettle();
    expect(gateway.saved, isNull);
    expect(find.text('مفتوح'), findsNothing);
    expect(find.text('الحالة غير مؤكدة'), findsOneWidget);
    await tester.tap(find.byKey(const Key('merchant_storefront_retry')));
    await tester.pumpAndSettle();
    expect(find.text('مغلق'), findsOneWidget);
  });

  testWidgets('anonymous merchants cannot create any customer booking',
      (tester) async {
    await pumpSpace(tester);
    await openService(tester, 'bookings');
    await tester.tap(find.byKey(const Key('booking_add_quick')));
    await tester.pump();
    expect(find.text('إضافة حجز سريع'), findsNothing);
    expect(find.textContaining('لا يمكن تسجيل حجز بلا عميل'), findsOneWidget);
    expect(state.movements.value, isEmpty);
    expect(state.relationships.value, isEmpty);
  });

  testWidgets('broadcast preview does not send or create financial entries',
      (tester) async {
    await pumpSpace(tester);
    await openService(tester, 'notices');
    expect(find.byKey(const Key('studio_add_photo')), findsNothing);
    await tester.enterText(
        find.byKey(const Key('broadcast_message')), 'بضاعة جديدة وصلت المتجر');
    await tester.ensureVisible(find.byKey(const Key('broadcast_review')));
    await tester.tap(find.byKey(const Key('broadcast_review')));
    await tester.pumpAndSettle();
    expect(find.text('مراجعة التنبيه'), findsOneWidget);
    expect(find.textContaining('لا يوجد إرسال فعلي'), findsOneWidget);
    expect(state.movements.value, isEmpty);
  });

  testWidgets('studio and engagement dashboard show no invented statistics',
      (tester) async {
    await pumpSpace(tester);
    await openService(tester, 'studio');
    expect(find.byKey(const Key('studio_add_photo')), findsOneWidget);
    expect(find.byKey(const Key('studio_add_video')), findsOneWidget);
    expect(find.text('تفاعل الجمهور'), findsNothing);
    await returnToGrid(tester);
    await openService(tester, 'statistics');
    expect(find.text('حمّل الحجوزات من الخادم لعرض الأرقام الموثقة.'),
        findsOneWidget);
    expect(find.text('المشاهدات'), findsOneWidget);
    expect(find.text('الإعجابات'), findsOneWidget);
    expect(find.text('المشاركات'), findsOneWidget);
  });

  testWidgets(
      'ratings are not invented; statistics and badge use server bookings',
      (tester) async {
    final gateway = _FakeStorefrontGateway()..withBooking = true;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
          body: MerchantSpaceTab(
        state: state,
        merchantId: 'm1',
        bookingGateway: gateway,
      )),
    ));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byKey(const Key('space_service_bookings')),
            matching: find.text('1')),
        findsOneWidget);
    await openService(tester, 'statistics');
    expect(find.text('بانتظار التأكيد: 1'), findsOneWidget);
    expect(find.byKey(const Key('booking_add_quick')), findsNothing);
    await returnToGrid(tester);
    await openService(tester, 'ratings');
    expect(
        find.text('تقييمات العملاء غير متصلة بالخادم حاليًا.'), findsOneWidget);
    expect(find.text('0 تقييم موثق'), findsNothing);
    await returnToGrid(tester);
    await openService(tester, 'bookings');
    expect(find.byKey(const Key('booking_export_pdf')), findsOneWidget);
    await tester.tap(find.byKey(const Key('open_bookings_screen')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workers_save_pdf')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('booking_export_pdf')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('space_service_bookings')), findsOneWidget);
  });
}
