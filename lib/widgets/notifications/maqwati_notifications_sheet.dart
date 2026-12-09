import 'package:flutter/material.dart';

import '../../services/fin08_api_client.dart';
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

class MaqwatiNotificationsSheet extends StatefulWidget {
  const MaqwatiNotificationsSheet({
    super.key,
    this.events = const <MaqwatiNotificationEvent>[],
    this.gateway,
  });

  // A verified live event can still be read if the durable inbox is unavailable.
  final List<MaqwatiNotificationEvent> events;
  final NotificationInboxGateway? gateway;

  @override
  State<MaqwatiNotificationsSheet> createState() =>
      _MaqwatiNotificationsSheetState();
}

class _MaqwatiNotificationsSheetState extends State<MaqwatiNotificationsSheet> {
  final _notices = <String, MaqwatiNotificationEvent>{};
  bool _loading = false, _loaded = false, _failed = false, _retryMore = false;
  String? _cursor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    final gateway = widget.gateway;
    if (gateway == null || _loading || (more && _cursor == null)) return;
    final cursor = more ? _cursor : null;
    setState(() {
      _loading = true;
      _failed = false;
      _retryMore = more;
    });
    try {
      final page = await gateway.notificationInbox(cursor: cursor);
      if (!mounted) return;
      setState(() {
        if (!more) _notices.clear();
        for (final row in page.items) {
          _notices.putIfAbsent(
            row.id,
            () => MaqwatiNotificationEvent(
              id: row.id,
              title: row.title,
              message: row.message,
              category: switch (row.source) {
                'financial' => 'المالية',
                'booking' => 'الحجوزات',
                'subscription' => 'الاشتراكات',
                'engagement' => 'المشاركة',
                'staff' => 'مساحات العمل',
                _ => 'تنبيه',
              },
              receivedAt: row.at,
            ),
          );
        }
        _cursor = page.nextCursor;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final events = _loaded ? _notices.values.toList() : widget.events;
    final localizations = MaterialLocalizations.of(context);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .78,
        child: CustomScrollView(
          key: const Key('notification_inbox'),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
              sliver: SliverToBoxAdapter(
                child: Row(
                  children: [
                    const Image(
                      image: AssetImage(PremiumTokens.logoAsset),
                      width: 48,
                      height: 48,
                      semanticLabel: 'شعار مقوتي لينك',
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'التنبيهات والحجوزات',
                        style: TextStyle(
                          color: c.text,
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    if (widget.gateway != null)
                      IconButton(
                        key: const Key('notification_inbox_refresh'),
                        onPressed: _loading ? null : () => _load(),
                        tooltip: 'تحديث التنبيهات',
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                  ],
                ),
              ),
            ),
            if (events.isEmpty && !_loading && !_failed)
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    const MaqwatiPeekingMascot(
                      key: Key('notifications_empty_mascot'),
                      animate: false,
                      size: 75,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _loaded
                          ? 'لا توجد تنبيهات في حسابك حالياً.'
                          : 'لا توجد تنبيهات متصلة بالخادم حالياً.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.muted),
                    ),
                  ],
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverList.builder(
                itemCount: events.length,
                itemBuilder: (_, index) {
                  final event = events[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: MaqwatiArrivalCard(
                      key: ValueKey(event.id),
                      category:
                          '${event.category} • ${localizations.formatShortDate(event.receivedAt.toLocal())}',
                      title: event.title,
                      message: event.message,
                    ),
                  );
                },
              ),
            ),
            if (_loading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: 'تحميل التنبيهات',
                    ),
                  ),
                ),
              ),
            if (_failed || (_cursor != null && !_loading))
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    children: [
                      if (_failed)
                        const Text('تعذر تحميل التنبيهات من الخادم.'),
                      OutlinedButton(
                        key: const Key('notification_inbox_more'),
                        onPressed: _loading
                            ? null
                            : () => _load(more: !_failed || _retryMore),
                        child: Text(
                          _failed ? 'إعادة المحاولة' : 'تحميل تنبيهات أقدم',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
