import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/theme/premium_tokens.dart';
import 'package:qat_link/widgets/notifications/maqwati_notifications_sheet.dart';
import 'package:qat_link/widgets/notifications/maqwati_peeking_mascot.dart';

void main() {
  testWidgets('new booking card shows mascot and genuine event body', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: MaqwatiArrivalCard(
            title: 'حجز مؤكد للتجهيز',
            message: 'طلب تجريبي داخل الاختبار فقط',
            category: 'حجز',
            isNew: true,
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('maqwati_arrival_card')), findsOneWidget);
    expect(find.byKey(const Key('maqwati_mascot_peek')), findsOneWidget);
    expect(find.text('حجز مؤكد للتجهيز'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mascot portrait fills the notification circle without logo overflow',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: MaqwatiPeekingMascot(animate: false, size: 72)),
          ),
        ),
      );
      expect(
        find.byKey(const Key('maqwati_peek_circular_crop')),
        findsOneWidget,
      );
      expect(find.byType(OverflowBox), findsNothing);
      final photo = tester.widget<Image>(
        find.byKey(const Key('maqwati_peek_source_logo')),
      );
      expect(photo.fit, BoxFit.cover);
      expect(photo.alignment, Alignment.topCenter);
      expect(
        (photo.image as ResizeImage).imageProvider,
        const AssetImage('assets/images/maqwati_approved_character.png'),
      );
      expect(
        tester.getSize(find.byKey(const Key('maqwati_mascot_peek'))),
        const Size(72, 72),
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    testWidgets('pink arrival uses approved feminine asset (dark=$dark)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(dark: dark, pink: true),
          home: const Scaffold(
            body: Center(child: MaqwatiPeekingMascot(animate: false)),
          ),
        ),
      );
      final image = tester.widget<Image>(
        find.byKey(const Key('maqwati_peek_source_logo')),
      );
      expect(
        (image.image as ResizeImage).imageProvider,
        AssetImage(
          PremiumVisualPalette.select(pink: true, dark: dark).characterAsset,
        ),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('honors reduced motion accessibility setting', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const Scaffold(body: MaqwatiPeekingMascot()),
        ),
      ),
    );
    expect(find.byKey(const Key('maqwati_mascot_peek')), findsOneWidget);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty notification inbox does not invent a received alert', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: MaqwatiNotificationsSheet()),
      ),
    );
    expect(find.text('لا توجد تنبيهات متصلة بالخادم حالياً.'), findsOneWidget);
    expect(find.byKey(const Key('maqwati_arrival_card')), findsNothing);
    expect(find.byKey(const Key('preview_mascot_animation')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('server-provided event appears with the official mascot', (
    tester,
  ) async {
    final now = DateTime.now();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: MaqwatiNotificationsSheet(
            events: [
              MaqwatiNotificationEvent(
                id: 'verified-123',
                category: 'حجز',
                title: 'تم استلام طلبك',
                message: 'بانتظار التأكيد',
                receivedAt: now,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('تم استلام طلبك'), findsOneWidget);
    expect(find.byKey(const Key('maqwati_mascot_peek')), findsOneWidget);
  });
}
