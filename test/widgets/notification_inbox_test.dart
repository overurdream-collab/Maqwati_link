import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/screens/customer_app_shell.dart';
import 'package:qat_link/screens/merchant_app_shell.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/theme/app_theme.dart';

void main() {
  for (final role in [ParticipantRole.merchant, ParticipantRole.customer]) {
    testWidgets('${role.name} bell loads real sections and older rows', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(430, 920));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final gateway = _InboxGateway();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: role == ParticipantRole.merchant
              ? MerchantAppShell(
                  isDark: false,
                  onToggleTheme: () {},
                  merchantId: 'merchant-fixture',
                  gateway: gateway,
                )
              : CustomerAppShell(
                  isDark: false,
                  onToggleTheme: () {},
                  customerId: 'customer-fixture',
                  verifiedSession: true,
                  claimsGateway: gateway,
                ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('التنبيهات'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('notification_inbox')), findsOneWidget);
      expect(find.text('حجز جديد'), findsOneWidget);
      expect(find.text('تحديث حركة مالية'), findsOneWidget);
      expect(find.text('تنبيه الاشتراك'), findsOneWidget);
      expect(gateway.cursors, equals([null]));
      final more = find.byKey(const Key('notification_inbox_more'));
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('تعذر تحميل التنبيهات من الخادم.'), findsOneWidget);
      expect(find.text('تنبيه الاشتراك'), findsOneWidget);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(gateway.cursors, equals([null, 'older', 'older']));
      expect(find.text('تنبيه الاشتراك'), findsOneWidget);
      final inboxScroll = find.descendant(
        of: find.byKey(const Key('notification_inbox')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(find.text('دعوة عمل'), 120,
          scrollable: inboxScroll);
      expect(find.text('دعوة عمل'), findsOneWidget);
      expect(find.text('تنبيه المشاركة'), findsOneWidget);
    });
  }

  testWidgets('unverified customer does not request the private inbox', (
    tester,
  ) async {
    final gateway = _InboxGateway();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: CustomerAppShell(
          isDark: false,
          onToggleTheme: () {},
          customerId: 'unverified',
          claimsGateway: gateway,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('التنبيهات'));
    await tester.pumpAndSettle();
    expect(gateway.cursors, isEmpty);
    expect(find.text('حجز جديد'), findsNothing);
  });
}

class _InboxGateway implements Fin08ClaimsGateway, NotificationInboxGateway {
  final cursors = <String?>[];
  bool failed = false;

  @override
  Future<Fin08Page<InboxNotice>> notificationInbox({String? cursor}) async {
    cursors.add(cursor);
    final date = DateTime.utc(2026, 12, 9);
    if (cursor == 'older') {
      if (!failed) {
        failed = true;
        throw const Fin08ApiError('test unavailable');
      }
      return Fin08Page([
        InboxNotice(
          'engagement:a',
          'تنبيه المشاركة',
          'إشعار المشاركة',
          'engagement',
          date,
        ),
        InboxNotice('staff:a', 'دعوة عمل', 'إشعار الدعوة', 'staff', date),
      ], null);
    }
    return Fin08Page([
      InboxNotice('booking:a', 'حجز جديد', 'وصل الحجز', 'booking', date),
      InboxNotice(
        'financial:a',
        'تحديث حركة مالية',
        'عملية موثقة',
        'financial',
        date,
      ),
      InboxNotice(
        'subscription:a',
        'تنبيه الاشتراك',
        'إشعار الباقة',
        'subscription',
        date,
      ),
    ], 'older');
  }

  @override
  Future<Fin08Page<Fin08MerchantContact>> merchantContacts({
    String? cursor,
    int limit = 50,
    String? search,
  }) async =>
      const Fin08Page([], null);

  @override
  Future<List<Fin08CurrencyBuckets>> merchantClaimSummary() async => const [];

  @override
  Future<Fin08Page<Fin08CustomerRelationship>> customerRelationships({
    String? cursor,
    int limit = 50,
  }) async =>
      const Fin08Page([], null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
