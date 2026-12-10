import 'package:flutter/material.dart';
import '../../services/fin08_api_client.dart';
import '../../screens/subscriptions_screen.dart';
import '../../screens/engagement_screens.dart';
import '../../screens/staff_screens.dart';

/// Mandatory commercial notices are separate from financial notification events.
/// The persisted inbox is refreshed when a verified workspace opens/resumes.
class SubscriptionNotificationsHost extends StatefulWidget {
  const SubscriptionNotificationsHost(
      {super.key,
      required this.gateway,
      required this.child,
      this.navigatorKey});
  final Fin08HttpClaimsGateway? gateway;
  final Widget child;
  final GlobalKey<NavigatorState>? navigatorKey;
  @override
  State<SubscriptionNotificationsHost> createState() =>
      _SubscriptionNotificationsHostState();
}

class _SubscriptionNotificationsHostState
    extends State<SubscriptionNotificationsHost> with WidgetsBindingObserver {
  final _seen = <String>{};
  bool _loading = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _open(Widget page) {
    if (!mounted) return;
    final navigator = widget.navigatorKey?.currentState;
    if (widget.navigatorKey != null && navigator == null) return;
    (navigator ?? Navigator.of(context))
        .push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Future<void> _refresh() async {
    final gateway = widget.gateway;
    if (gateway == null || _loading || !mounted) return;
    _loading = true;
    try {
      final data = await gateway.sendSubscription('GET', 'notifications');
      if (!mounted) return;
      for (final row in data['items'] as List? ?? []) {
        final id = row['id'] as String?;
        if (id == null || _seen.contains(id)) continue;
        _seen.add(id);
        final messenger = ScaffoldMessenger.maybeOf(context);
        if (messenger == null) break;
        messenger
            .showSnackBar(SnackBar(
                duration: const Duration(seconds: 8),
                content: Text(row['message'] as String),
                action: SnackBarAction(
                    label: 'عرض الاشتراك',
                    onPressed: () {
                      _open(SubscriptionsScreen(gateway: gateway));
                    })))
            .closed
            .then((_) async {
          try {
            await gateway
                .sendSubscription('POST', 'notifications/$id/read', body: {});
          } catch (_) {
            /* Keep the persisted notice for a later verified visit. */
          }
        });
        break;
      }
    } catch (_) {
      /* A notification read must never block the financial workspace. */
    } finally {
      // Each inbox is independent: optional service failures cannot suppress paid notices.
      try {
        await _engagement(gateway);
      } catch (_) {}
      try {
        await _staff(gateway);
      } catch (_) {}
      _loading = false;
    }
  }

  Future<void> _engagement(Fin08HttpClaimsGateway gateway) async {
    final data = await gateway.sendEngagement('GET', 'notifications');
    if (!mounted) return;
    for (final row in data['items'] as List? ?? []) {
      final id = row['id'] as String;
      if (!_seen.add('engagement:$id')) continue;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      messenger
          .showSnackBar(SnackBar(
              content: Text(row['message'] as String),
              action: SnackBarAction(
                  label: 'شاركنا رأيك',
                  onPressed: () =>
                      _open(EngagementHubScreen(gateway: gateway)))))
          .closed
          .then((_) async {
        try {
          await gateway
              .sendEngagement('POST', 'notifications/$id/read', body: {});
        } catch (_) {}
      });
      break;
    }
  }

  Future<void> _staff(Fin08HttpClaimsGateway gateway) async {
    final data = await gateway.sendStaff('GET', 'mine');
    if (!mounted) return;
    final invitations = (data['items'] as List? ?? [])
        .where((row) => row['status'] == 'invited')
        .toList();
    if (invitations.isEmpty ||
        !_seen.add('staff:' + invitations.map((r) => r['id']).join(',')))
      return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: const Text('لديك دعوة للعمل ضمن متجر. راجع مساحات العمل.'),
        action: SnackBarAction(
            label: 'عرض الدعوات',
            onPressed: () => _open(StaffHubScreen(gateway: gateway)))));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
