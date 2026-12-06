import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/storefront_models.dart';
import 'package:qat_link/screens/merchant_space_screen.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/theme/app_theme.dart';

class _FakeStorefrontGateway implements BookingGateway {
  StorefrontDraft? saved;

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
      BookingPage(const [], null);

  @override
  Future<StorefrontRecord> merchantStorefront() async => StorefrontRecord(
        merchantId: 'm1',
        storeName: '',
        governorate: '',
        market: '',
        locationUrl: '',
        isOpen: false,
        ads: const [],
        media: const [],
      );

  @override
  Future<StorefrontRecord> saveMerchantStorefront(StorefrontDraft draft) async {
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

  testWidgets('store page has approved banner/status/address and booking CTA',
      (tester) async {
    await pumpSpace(tester);
    expect(find.text('مساحتي'), findsOneWidget);
    expect(find.byKey(const Key('store_open_toggle')), findsOneWidget);
    expect(find.text('مغلق'), findsOneWidget);
    expect(find.byKey(const Key('edit_store_location')), findsOneWidget);
    expect(find.text('حجوزات اليوم'), findsOneWidget);
    expect(find.byKey(const Key('booking_add_quick')), findsOneWidget);
    await tester.tap(find.byKey(const Key('store_open_toggle')));
    await tester.pump();
    expect(find.text('مفتوح'), findsOneWidget);
  });

  testWidgets('opening the store publishes the change to the server',
      (tester) async {
    final gateway = _FakeStorefrontGateway();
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
    await tester.tap(find.byKey(const Key('store_open_toggle')));
    await tester.pumpAndSettle();
    expect(gateway.saved, isNotNull);
    expect(gateway.saved!.isOpen, isTrue);
    expect(find.text('مفتوح'), findsOneWidget);
  });

  testWidgets('anonymous merchants cannot create any customer booking',
      (tester) async {
    await pumpSpace(tester);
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
    await tester.scrollUntilVisible(
      find.text('تنبيهات العملاء'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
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
    await tester.scrollUntilVisible(find.text('استوديو التاجر'), 260,
        scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('studio_add_photo')), findsOneWidget);
    expect(find.byKey(const Key('studio_add_video')), findsOneWidget);
    await tester.scrollUntilVisible(find.text('تفاعل الجمهور'), 260,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('المشاهدات'), findsOneWidget);
    expect(find.text('الإعجابات'), findsOneWidget);
    expect(find.text('المشاركات'), findsOneWidget);
  });
}
