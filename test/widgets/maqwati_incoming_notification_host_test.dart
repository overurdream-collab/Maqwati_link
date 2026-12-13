import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/widgets/notifications/maqwati_incoming_notification_host.dart';
import 'package:qat_link/widgets/notifications/maqwati_notifications_sheet.dart';

void main() {
  testWidgets('authenticated new event triggers peeking heads-up once', (
    tester,
  ) async {
    final event = MaqwatiNotificationEvent(
      id: 'real-event-001',
      title: 'وصل الحجز',
      message: 'تم تسليم الإشعار من نظام التنبيهات',
      category: 'حجوزات',
      receivedAt: DateTime(2026, 11, 19),
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: MaqwatiIncomingNotificationHost(
          child: Scaffold(body: Text('الرئيسية')),
        ),
      ),
    );
    expect(find.byKey(const Key('maqwati_heads_up')), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: MaqwatiIncomingNotificationHost(
          event: event,
          child: const Scaffold(body: Text('الرئيسية')),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('maqwati_heads_up')), findsOneWidget);
    expect(find.text('وصل الحجز'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(tester.takeException(), isNull);
  });

  for (final role in ParticipantRole.values) {
    testWidgets(
      '${role.name} receives counterpart bookings in the shared host',
      (tester) async {
        final gateway = _BookingArrivals();
        final counterpart = role == ParticipantRole.merchant
            ? ParticipantRole.customer
            : ParticipantRole.merchant;
        final opened = <MaqwatiNotificationEvent>[];
        final original = DateTime.utc(2026, 12, 9, 10);
        BookingArrival arrival(
          String id,
          ParticipantRole actor,
          DateTime date, {
          String status = 'awaiting_confirmation',
          DateTime? updatedAt,
          ParticipantRole? updatedBy,
        }) => BookingArrival(
          id: id,
          status: status,
          createdAt: date,
          updatedAt: updatedAt ?? date,
          createdBy: actor,
          updatedBy: updatedBy ?? actor,
        );

        gateway.rows = [arrival('old', counterpart, original)];
        await tester.pumpWidget(
          MaterialApp(
            home: MaqwatiIncomingNotificationHost(
              child: const Scaffold(body: Text('الرئيسية')),
              bookingGateway: gateway,
              bookingRole: role,
              bookingScope: 'verified-owner',
              onOpen: opened.add,
            ),
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('maqwati_heads_up')), findsNothing);

        final later = original.add(const Duration(seconds: 10));
        gateway.rows = [
          arrival('self', role, later),
          arrival('counterpart', counterpart, later),
          ...gateway.rows,
        ];
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(gateway.roles, [role, role]);
        expect(find.text('وصل حجز جديد'), findsOneWidget);
        expect(find.byKey(const Key('maqwati_mascot_peek')), findsOneWidget);
        await tester.tap(find.byKey(const Key('maqwati_arrival_card')));
        expect(opened.single.id, contains('booking:counterpart:'));

        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('maqwati_heads_up')).hitTestable(),
          findsNothing,
        );
        expect(opened.length, 1);

        gateway.rows = [
          arrival(
            'counterpart',
            counterpart,
            later,
            status: 'cancelled',
            updatedBy: counterpart,
            updatedAt: later.add(const Duration(seconds: 10)),
          ),
          ...gateway.rows.where((row) => row.id != 'counterpart'),
        ];
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(find.text('تحديث حالة الحجز'), findsOneWidget);
        expect(find.text('ملغي'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
        expect(gateway.roles, [role, role, role, role]);
      },
    );
  }
}

class _BookingArrivals implements BookingArrivalsGateway {
  List<BookingArrival> rows = [];
  final roles = <ParticipantRole>[];

  @override
  Future<List<BookingArrival>> bookingArrivals(ParticipantRole role) async {
    roles.add(role);
    return rows;
  }
}
