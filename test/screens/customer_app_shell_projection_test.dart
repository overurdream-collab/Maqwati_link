import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/models/storefront_models.dart';
import 'package:qat_link/screens/customer_app_shell.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/fin13_ledger_gateway.dart';
import 'package:qat_link/theme/app_theme.dart';

class _FakeClaimsGateway implements Fin08ClaimsGateway {
  _FakeClaimsGateway({required this.relationships, required this.claims});

  final List<Fin08CustomerRelationship> relationships;
  final List<Fin08PreviousClaim> claims;

  @override
  Future<Fin08Page<Fin08CustomerRelationship>> customerRelationships({
    String? cursor,
    int limit = 50,
  }) async =>
      Fin08Page(relationships, null);

  @override
  Future<Fin08Page<Fin08PreviousClaim>> customerPreviousClaims({
    String? cursor,
    int limit = 50,
  }) async =>
      Fin08Page(claims, null);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeBookingGateway implements BookingGateway {
  _FakeBookingGateway(this.records, {this.settings});

  final List<BookingRecord> records;
  final BookingSettingsRecord? settings;

  @override
  Future<BookingSettingsRecord> customerMerchantBookingSettings(
          String merchantId) async =>
      settings ??
      BookingSettingsRecord(
        merchantId: merchantId,
        enabled: false,
        allDay: false,
        opensAtMinute: 480,
        closesAtMinute: 1200,
      );

  @override
  Future<BookingPage> customerBookings({
    String? status,
    String? cursor,
    int limit = 50,
  }) async =>
      BookingPage(records, null);

  @override
  Future<List<StorefrontSummary>> customerPublicStores(
          {int limit = 50}) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeStorefrontGateway implements BookingGateway {
  _FakeStorefrontGateway(this.record);

  final StorefrontRecord record;

  @override
  Future<BookingSettingsRecord> customerMerchantBookingSettings(
          String merchantId) async =>
      BookingSettingsRecord(
        merchantId: merchantId,
        enabled: true,
        allDay: false,
        opensAtMinute: 480,
        closesAtMinute: 1200,
      );

  @override
  Future<StorefrontRecord> customerMerchantStorefront(
          String merchantId) async =>
      record;

  @override
  Future<List<StorefrontSummary>> customerPublicStores(
          {int limit = 50}) async =>
      [
        StorefrontSummary(
          merchantId: record.merchantId,
          storeName: record.storeName,
          governorate: record.governorate,
          market: record.market,
          isOpen: record.isOpen,
          acceptsBookings: true,
        ),
      ];

  @override
  Future<StorefrontRecord> customerPublicStorefront(String merchantId) async =>
      record;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeLedger implements Fin13LedgerGateway {
  _FakeLedger(this.operationsByRelationship, {this.policyEnabled = false});

  final Map<String, List<Fin13Operation>> operationsByRelationship;
  bool policyEnabled;

  @override
  Future<Fin13Page> operations(
    String relationship, {
    String? cursor,
    int limit = 50,
  }) async =>
      Fin13Page(operationsByRelationship[relationship] ?? const [], null);

  @override
  Future<Fin13Policy> policy(String relationship) async =>
      Fin13Policy(policyEnabled, 1, null);

  @override
  Future<Fin13Policy> setPolicy(String relationship,
      {required bool enabled}) async {
    policyEnabled = enabled;
    return Fin13Policy(policyEnabled, 2, DateTime.utc(2026, 12, 4));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  testWidgets(
      'verified customer shell loads relationships, operations and claims from gateways',
      (tester) async {
    final gateway = _FakeClaimsGateway(
      relationships: [
        Fin08CustomerRelationship(
          id: 'r1',
          merchantId: 'm1',
          merchantName: 'تاجر أ',
          status: 'approved',
          createdAt: DateTime.utc(2026, 11, 20),
        ),
        Fin08CustomerRelationship(
          id: 'r2',
          merchantId: 'm2',
          merchantName: 'تاجر ب',
          status: 'pending',
          createdAt: DateTime.utc(2026, 11, 20),
        ),
      ],
      claims: [
        Fin08PreviousClaim(
          id: 'c1',
          merchantId: 'm1',
          merchantName: 'تاجر أ',
          amount: Decimal.parse('120'),
          currency: CurrencyCode.yer,
          createdAt: DateTime.utc(2026, 11, 21),
          stage: Fin08Stage.awaitingReview,
        ),
      ],
    );
    final ledger = _FakeLedger({
      'r1': [
        Fin13Operation(
          'op-pending',
          MovementType.debt,
          Decimal.parse('400'),
          CurrencyCode.yer,
          'pending',
          'm1',
          'merchant',
          DateTime.utc(2026, 11, 22),
          'manual',
          'دين معلق',
          null,
        ),
        Fin13Operation(
          'op-approved',
          MovementType.payment,
          Decimal.parse('100'),
          CurrencyCode.yer,
          'approved',
          'customer-1',
          'customer',
          DateTime.utc(2026, 11, 22),
          'manual',
          'دفعة معتمدة',
          null,
        ),
      ],
      'r2': const [],
    });

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CustomerAppShell(
        isDark: false,
        onToggleTheme: () {},
        customerId: 'customer-1',
        verifiedSession: true,
        claimsGateway: gateway,
        ledgerGateway: ledger,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('معاينة واجهات العميل'), findsNothing);
    await tester.drag(find.byType(ListView).first, const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('2 عملية بانتظار قرارك المستقل.'), findsOneWidget,
        reason:
            'The pending operation and the untouched claim both need the customer.');
    expect(find.textContaining('1 طلب ارتباط معلق.'), findsOneWidget);

    await tester.drag(find.byType(ListView).hitTestable().first, const Offset(0, 90));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('customer_nav_1')));
    await tester.pumpAndSettle();
    expect(find.text('سجل الحركة'), findsOneWidget);
    await tester.drag(find.text('سجل الحركة'), const Offset(0, -520));
    await tester.pumpAndSettle();
    expect(find.text('تاجر أ'), findsWidgets);
    expect(find.byKey(const Key('customer_open_ledger_r1')), findsOneWidget);

    await tester.drag(find.byType(ListView).hitTestable().first, const Offset(0, 90));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('customer_nav_3')));
    await tester.pumpAndSettle();
    await tester.drag(find.text('التجار وحساباتك'), const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('customer_relation_r1')), findsOneWidget);
    expect(find.byKey(const Key('customer_relation_r2')), findsOneWidget);

    await tester.tap(find.byKey(const Key('customer_enter_store_r1')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('customer_merchant_store_book')), findsOneWidget);
    expect(find.byKey(const Key('customer_merchant_store_statement')),
        findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('استوديو تاجر أ'), findsOneWidget);
    expect(find.text('لا توجد صور منشورة حالياً'), findsOneWidget);
    expect(find.text('لا توجد إعلانات منشورة'), findsOneWidget);
    expect(find.text('لم تُنشر بيانات الموقع بعد.'), findsOneWidget);
  });

  testWidgets('verified customer shell shows bookings loaded from the server',
      (tester) async {
    final bookingGateway = _FakeBookingGateway([
      BookingRecord.fromJson({
        'booking_id': 'booking-1',
        'merchant_id': 'm1',
        'merchant_display_name': 'متجر السدر',
        'customer_id': 'customer-1',
        'customer_name': 'عميل اختبار',
        'customer_phone': '770000000',
        'item': 'عسل سدر',
        'bundles': 2,
        'booking_day': '2026-12-02',
        'pickup_time': '11:00',
        'note': null,
        'unit_price': '2500',
        'currency': 'YER',
        'settlement': 'unknown',
        'status': 'awaiting_confirmation',
        'created_by_role': 'customer',
        'created_at': '2026-12-01T08:00:00.000Z',
        'updated_at': '2026-12-01T08:00:00.000Z',
      }),
    ]);

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CustomerAppShell(
        isDark: false,
        onToggleTheme: () {},
        customerId: 'customer-1',
        verifiedSession: true,
        bookingGateway: bookingGateway,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('customer_nav_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حجوزاتي'));
    await tester.pumpAndSettle();

    expect(find.text('متجر السدر'), findsOneWidget);
    expect(find.textContaining('عسل سدر'), findsOneWidget);
    expect(find.textContaining('بانتظار اعتماد التاجر'), findsOneWidget);
  });

  testWidgets(
      'merchant store loads booking settings and previews studio content',
      (tester) async {
    final state = AppState();
    addTearDown(state.dispose);
    final gateway = _FakeBookingGateway(
      const [],
      settings: const BookingSettingsRecord(
        merchantId: 'm1',
        enabled: true,
        allDay: true,
        opensAtMinute: 480,
        closesAtMinute: 1200,
      ),
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CustomerMerchantStoreScreen(
        state: state,
        customerId: 'customer-1',
        merchantId: 'm1',
        merchantName: 'تاجر أ',
        bookingGateway: gateway,
        store: const CustomerPublicStore(
          merchantId: 'm1',
          name: 'متجر أ',
          governorate: 'صنعاء',
          market: 'سوق معين',
          isOpen: true,
          acceptsBookings: true,
          description: 'وصف المتجر',
        ),
        studioPosts: [
          CustomerStudioPost(
            id: 'post-1',
            merchantId: 'm1',
            merchantName: 'تاجر أ',
            caption: 'صورة المنتج',
            createdAt: DateTime.utc(2026, 12, 1),
          ),
        ],
      ),
    ));
    await tester.pumpAndSettle();

    final book = tester.widget<FilledButton>(
        find.byKey(const Key('customer_merchant_store_book')));
    expect(book.onPressed, isNotNull);
    expect(find.text('طلب حجز'), findsOneWidget);
    expect(find.byKey(const Key('customer_store_banner')), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('صورة المنتج'), findsOneWidget);
    expect(find.text('لا توجد صور منشورة حالياً'), findsNothing);
    expect(find.text('لا توجد إعلانات منشورة'), findsOneWidget);
  });

  testWidgets('merchant store loads published storefront from the server',
      (tester) async {
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    final gateway = _FakeStorefrontGateway(StorefrontRecord(
      merchantId: 'm1',
      storeName: 'متجر من الخادم',
      governorate: 'عدن',
      market: 'المنصورة',
      locationUrl: 'https://maps.example.com/server-store',
      isOpen: true,
      banner: const StorefrontBanner(mime: 'image/png', base64: png),
      ads: const [StorefrontAd(title: 'إعلان الخادم', body: 'عرض منشور')],
      media: const [
        StorefrontMedia(
          id: 'media-1',
          kind: 'image',
          mime: 'image/png',
          caption: 'صورة الخادم',
          dataBase64: png,
        ),
      ],
    ));
    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CustomerMerchantStoreScreen(
        state: state,
        customerId: 'customer-1',
        merchantId: 'm1',
        merchantName: 'تاجر أ',
        relationshipId: 'r1',
        bookingGateway: gateway,
        studioPosts: const [],
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('متجر من الخادم'), findsWidgets);
    await tester.drag(find.byType(ListView).last, const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('customer_store_media_media-1')), findsOneWidget);
    expect(find.text('إعلان الخادم'), findsOneWidget);
    expect(find.byKey(const Key('customer_store_open_map')), findsOneWidget);
  });

  testWidgets('customer discover loads published stores from the server',
      (tester) async {
    final gateway = _FakeStorefrontGateway(StorefrontRecord(
      merchantId: 'm1',
      storeName: 'متجر الدليل',
      governorate: 'صنعاء',
      market: 'سوق معين',
      locationUrl: '',
      isOpen: true,
      ads: const [],
      media: const [],
    ));
    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CustomerAppShell(
        isDark: false,
        onToggleTheme: () {},
        customerId: 'customer-1',
        verifiedSession: true,
        state: state,
        bookingGateway: gateway,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('customer_nav_4')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('public_store_m1')), findsOneWidget);
    expect(find.text('متجر الدليل'), findsOneWidget);
  });

  testWidgets('public store details loads published storefront from server',
      (tester) async {
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    final gateway = _FakeStorefrontGateway(StorefrontRecord(
      merchantId: 'm1',
      storeName: 'متجر من الخادم',
      governorate: 'عدن',
      market: 'المنصورة',
      locationUrl: 'https://maps.example.com/public-store',
      isOpen: true,
      banner: const StorefrontBanner(mime: 'image/png', base64: png),
      ads: const [StorefrontAd(title: 'إعلان المتجر', body: 'عرض منشور')],
      media: const [
        StorefrontMedia(
          id: 'public-media-1',
          kind: 'image',
          mime: 'image/png',
          caption: 'صورة المتجر',
          dataBase64: png,
        ),
      ],
    ));
    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CustomerPublicStoreDetailsScreen(
        state: state,
        customerId: 'customer-1',
        bookingGateway: gateway,
        store: const CustomerPublicStore(
          merchantId: 'm1',
          name: 'متجر قديم',
          governorate: 'صنعاء',
          market: 'سوق قديم',
          isOpen: false,
          acceptsBookings: false,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('متجر من الخادم'), findsWidgets);
    expect(find.text('متجر قديم'), findsNothing);
    expect(
        find.byKey(const Key('customer_public_store_banner')), findsOneWidget);
    final book = tester
        .widget<FilledButton>(find.byKey(const Key('customer_store_book')));
    expect(book.onPressed, isNotNull);

    await tester.drag(find.byType(ListView).last, const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('customer_store_media_public-media-1')),
        findsOneWidget);
    expect(find.text('إعلان المتجر'), findsOneWidget);
    expect(find.byKey(const Key('customer_public_store_open_map')),
        findsOneWidget);
  });

  testWidgets('merchant store shows banner, auto-debt, ads and location',
      (tester) async {
    final state = AppState();
    addTearDown(state.dispose);
    final ledger = _FakeLedger(const {}, policyEnabled: true);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CustomerMerchantStoreScreen(
        state: state,
        customerId: 'customer-1',
        merchantId: 'm1',
        merchantName: 'تاجر أ',
        relationshipId: 'r1',
        ledgerGateway: ledger,
        store: const CustomerPublicStore(
          merchantId: 'm1',
          name: 'متجر أ',
          governorate: 'صنعاء',
          market: 'سوق معين',
          isOpen: true,
          acceptsBookings: true,
          locationUrl: 'https://maps.example.com/store',
          ads: [
            StorefrontAd(title: 'عرض خاص', body: 'خصم على العسل'),
          ],
        ),
        studioPosts: const [],
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('customer_store_banner')), findsOneWidget);
    final autoDebt = tester.widget<SwitchListTile>(
        find.byKey(const Key('customer_store_auto_debt')));
    expect(autoDebt.value, isTrue);
    expect(find.text('مفتوح'), findsWidgets);

    await tester.drag(find.byType(ListView).last, const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('عرض خاص'), findsOneWidget);
    expect(find.textContaining('سوق معين'), findsWidgets);
    expect(find.byKey(const Key('customer_store_open_map')), findsOneWidget);
  });
}
