import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/fin08_api_client.dart';
import 'maqwati_notifications_sheet.dart';
import 'maqwati_peeking_mascot.dart';

/// Overlay for notifications received while the Flutter app is foregrounded.
/// Provide authenticated server events through [event]. Does not register for
/// push, fabricate arrival, or draw on top of other Android applications.
class MaqwatiIncomingNotificationHost extends StatefulWidget {
  const MaqwatiIncomingNotificationHost({
    super.key,
    required this.child,
    this.event,
    this.onOpen,
    this.bookingGateway,
    this.bookingRole,
    this.bookingScope,
  });
  final Widget child;
  final MaqwatiNotificationEvent? event;
  final ValueChanged<MaqwatiNotificationEvent>? onOpen;
  final BookingArrivalsGateway? bookingGateway;
  final ParticipantRole? bookingRole;
  // A verified account identifier; changing accounts clears the old baseline.
  final String? bookingScope;

  @override
  State<MaqwatiIncomingNotificationHost> createState() =>
      _MaqwatiIncomingNotificationHostState();
}

class _MaqwatiIncomingNotificationHostState
    extends State<MaqwatiIncomingNotificationHost>
    with WidgetsBindingObserver {
  MaqwatiNotificationEvent? _displayed;
  Timer? _hideTimer;
  bool _visible = false;
  final _seen = <String>{};
  final _bookingBaseline = <String, BookingArrival>{};
  final _bookingPending = Queue<MaqwatiNotificationEvent>();
  bool _seededBookings = false;
  bool _bookingPolling = false;
  int _bookingGeneration = 0;
  Timer? _bookingTimer;

  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  void _startBookingWatcher() {
    _bookingTimer?.cancel();
    if (widget.bookingGateway == null ||
        widget.bookingRole == null ||
        (widget.bookingScope?.isEmpty ?? true) ||
        !_foreground) {
      return;
    }
    _bookingTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_refreshBookings()),
    );
    unawaited(_refreshBookings());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startBookingWatcher();
    } else {
      _bookingTimer?.cancel();
    }
  }

  Future<void> _refreshBookings() async {
    if (!mounted || _bookingPolling || !_foreground) return;
    final role = widget.bookingRole;
    final gateway = widget.bookingGateway;
    if (role == null || gateway == null || widget.bookingScope == null) return;
    final generation = _bookingGeneration;
    _bookingPolling = true;
    try {
      final arrivals = await gateway.bookingArrivals(role);
      if (!mounted || generation != _bookingGeneration || !_foreground) return;
      DateTime? latestUpdate = _latestBookingRead;
      final events = <MaqwatiNotificationEvent>[];
      for (final row in arrivals) {
        if (latestUpdate == null || row.updatedAt.isAfter(latestUpdate)) {
          latestUpdate = row.updatedAt;
        }
        final prior = _bookingBaseline[row.id];
        if (prior != null && !row.updatedAt.isAfter(prior.updatedAt)) continue;
        _bookingBaseline.remove(row.id);
        _bookingBaseline[row.id] = row;
        if (!_seededBookings) continue;
        final newlyVisible =
            prior == null &&
            (_latestBookingRead == null ||
                !row.updatedAt.isBefore(_latestBookingRead!));
        final counterpartCreated =
            newlyVisible &&
            row.createdBy != role &&
            !row.updatedAt.isAfter(row.createdAt);
        final counterpartChanged =
            (prior != null
                ? row.status != prior.status
                : newlyVisible && row.updatedAt.isAfter(row.createdAt)) &&
            (row.updatedBy != null
                ? row.updatedBy != role
                : role == ParticipantRole.customer &&
                      const {
                        'confirmed',
                        'preparing',
                        'ready',
                        'collected',
                      }.contains(row.status));
        if (!counterpartCreated && !counterpartChanged) continue;
        final status = switch (row.status) {
          'confirmed' => 'تم التأكيد',
          'preparing' => 'قيد التجهيز',
          'ready' => 'جاهز للاستلام',
          'collected' => 'تم الاستلام',
          'cancelled' => 'ملغي',
          _ => 'بانتظار التأكيد',
        };
        events.add(
          MaqwatiNotificationEvent(
            id: 'booking:${row.id}:${row.updatedAt.toUtc().toIso8601String()}',
            title: counterpartCreated ? 'وصل حجز جديد' : 'تحديث حالة الحجز',
            message: status,
            category: 'حجز',
            receivedAt: row.updatedAt,
          ),
        );
      }
      _latestBookingRead = latestUpdate;
      _seededBookings = true;
      while (_bookingBaseline.length > 200) {
        _bookingBaseline.remove(_bookingBaseline.keys.first);
      }
      if (events.isNotEmpty) {
        setState(() {
          _bookingPending.addAll(events);
          while (_bookingPending.length > 50) {
            _bookingPending.removeLast();
          }
          if (!_visible) _showNextBooking();
        });
      }
    } catch (_) {
      // Retain the previous baseline when the booking service is unavailable.
    } finally {
      if (generation == _bookingGeneration) _bookingPolling = false;
    }
  }

  DateTime? _latestBookingRead;

  void _showNextBooking() {
    while (_bookingPending.isNotEmpty && !_visible) {
      _show(_bookingPending.removeFirst());
    }
  }

  void _dismiss() {
    _hideTimer?.cancel();
    _visible = false;
    if (_foreground) _showNextBooking();
  }

  void _show(MaqwatiNotificationEvent incoming) {
    if (!_seen.add(incoming.id)) return;
    if (_seen.length > 100) _seen.remove(_seen.first);
    _hideTimer?.cancel();
    _displayed = incoming;
    _visible = true;
    _hideTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(_dismiss);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startBookingWatcher();
    });
    // A preloaded event must not trigger an arrival pop.
    if (widget.event != null) _seen.add(widget.event!.id);
  }

  @override
  void didUpdateWidget(covariant MaqwatiIncomingNotificationHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookingGateway != widget.bookingGateway ||
        oldWidget.bookingRole != widget.bookingRole ||
        oldWidget.bookingScope != widget.bookingScope) {
      _bookingGeneration++;
      _bookingPolling = false;
      _seededBookings = false;
      _latestBookingRead = null;
      _bookingBaseline.clear();
      _bookingPending.clear();
      if (_displayed?.category == 'حجز') {
        _hideTimer?.cancel();
        _displayed = null;
        _visible = false;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startBookingWatcher();
      });
    }
    final incoming = widget.event;
    if (incoming != null && incoming.id != oldWidget.event?.id) _show(incoming);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bookingTimer?.cancel();
    _hideTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Stack(
      children: [
        widget.child,
        if (_displayed != null)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 6,
            left: 12,
            right: 12,
            child: SafeArea(
              top: false,
              child: AnimatedSlide(
                key: const Key('maqwati_heads_up'),
                offset: _visible ? Offset.zero : const Offset(0, -1.8),
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 540),
                curve: Curves.easeOutBack,
                child: IgnorePointer(
                  ignoring: !_visible,
                  child: Semantics(
                    hidden: !_visible,
                    liveRegion: _visible,
                    child: Material(
                      elevation: 10,
                      borderRadius: BorderRadius.circular(22),
                      child: MaqwatiArrivalCard(
                        key: ValueKey(_displayed!.id),
                        title: _displayed!.title,
                        message: _displayed!.message,
                        category: _displayed!.category,
                        isNew: !reduceMotion,
                        onTap: widget.onOpen == null
                            ? null
                            : () {
                                widget.onOpen!(_displayed!);
                                setState(_dismiss);
                              },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
