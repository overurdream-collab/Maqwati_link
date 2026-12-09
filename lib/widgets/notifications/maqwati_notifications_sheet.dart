import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/premium_tokens.dart';
import 'maqwati_peeking_mascot.dart';

/// The feed is empty until a trusted notifications API supplies real events.
/// This screen never reports that a synthetic sample was received.
class MaqwatiNotificationEvent {
  const MaqwatiNotificationEvent({
    required this.id,
    required this.title,
    required this.message,
    required this.category,
    required this.receivedAt,
  });
  final String id;
  final String title;
  final String message;
  final String category;
  final DateTime receivedAt;
}

MaqwatiNotificationEvent? financialNotificationEvent(Object? value) {
  if (value is! Map) return null;
  final id = value['id'];
  final title = value['title'];
  final message = value['message'];
  final received = value['received_at'];
  if (id is! String ||
      title is! String ||
      message is! String ||
      received is! String) {
    return null;
  }
  final receivedAt = DateTime.tryParse(received);
  if (receivedAt == null) return null;
  return MaqwatiNotificationEvent(
    id: id,
    title: title,
    message: message,
    category: 'financial',
    receivedAt: receivedAt,
  );
}

List<MaqwatiNotificationEvent> financialNotificationEvents(
  Map<String, dynamic> preview,
) {
  final notices = preview['notifications'];
  if (notices is! List) return const [];
  return notices
      .map(financialNotificationEvent)
      .whereType<MaqwatiNotificationEvent>()
      .toList();
}

class MaqwatiNotificationsSheet extends StatelessWidget {
  const MaqwatiNotificationsSheet({
    super.key,
    this.events = const <MaqwatiNotificationEvent>[],
  });

  final List<MaqwatiNotificationEvent> events;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Center(
              child: Image(
                image: AssetImage(PremiumTokens.logoAsset),
                width: 58,
                height: 58,
                semanticLabel: 'شعار مقوتي لينك',
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'التنبيهات والحجوزات',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: c.text,
                fontSize: 19,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 8),
            if (events.isEmpty) ...[
              const MaqwatiPeekingMascot(
                key: Key('notifications_empty_mascot'),
                animate: false,
                size: 75,
              ),
              const SizedBox(height: 9),
              Text(
                'لا توجد تنبيهات متصلة بالخادم حالياً.',
                textAlign: TextAlign.center,
                style: TextStyle(color: c.muted, fontSize: 13),
              ),
            ] else
              for (final event in events) ...[
                MaqwatiArrivalCard(
                  key: ValueKey(event.id),
                  category: event.category,
                  title: event.title,
                  message: event.message,
                  isNew:
                      DateTime.now()
                          .difference(event.receivedAt)
                          .inSeconds
                          .abs() <
                      30,
                ),
                const SizedBox(height: 9),
              ],
          ],
        ),
      ),
    );
  }
}
