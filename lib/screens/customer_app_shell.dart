import 'package:clock/clock.dart';
import '../widgets/home/home_currency_summary.dart';
import '../widgets/home/home_queue_card.dart';
import '../widgets/movement/movement_export_button.dart';
import '../services/movement_report.dart';
import '../widgets/workspace_scaffold.dart';
import '../services/financial_records_pager.dart';
import '../widgets/notifications/maqwati_notifications_sheet.dart';
import '../widgets/customers/customer_contact_qr_dialog.dart';
import '../widgets/notifications/maqwati_incoming_notification_host.dart';
import '../widgets/financial_offline_banner.dart';
import '../widgets/financial_queue_preview.dart';
import '../services/financial_sync.dart';
import 'engagement_screens.dart';
import 'staff_screens.dart';
import '../widgets/notifications/subscription_notifications_host.dart';
import 'subscriptions_screen.dart';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import '../widgets/maqwati_navigation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/app_models.dart';
import '../models/storefront_models.dart';
import '../services/app_state.dart';
import '../services/fin08_api_client.dart';
import '../services/fin08_customer_projection.dart';
import '../services/fin14_batch_gateway.dart';
import '../services/fin15_amendment_gateway.dart';
import '../services/fin13_ledger_gateway.dart';
import '../services/fin16_credit_gateway.dart';
import '../services/movement_calculator.dart';
import '../theme/app_colors.dart';
import '../theme/premium_tokens.dart';
import '../widgets/app_chrome.dart';
import '../widgets/account_settings_sheet.dart';
import '../widgets/home/hero_carousel.dart';
import '../widgets/finance_display.dart';
import '../widgets/merchant_space/booking_intake_policy.dart';
import '../widgets/merchant_space/client_store_booking_sheet.dart';
import '../widgets/merchant_space/customer_store_rating_sheet.dart';
import 'fin08_customer_claims_screen.dart';
import 'fin08_customer_relationships_screen.dart';
import 'fin13_relationship_ledger_screen.dart';

/// Customer role shell. Private data is shown only when the caller supplies a
/// customer ID from a verified server session. The default constructor is a
/// safe design preview with no financial identity or data.
class CustomerAppShell extends StatefulWidget {
  const CustomerAppShell({
    super.key,
    required this.isDark,
    required this.onToggleTheme,
    this.customerId,
    this.verifiedSession = false,
    this.loadCustomerContactPhone,
    this.customerName = 'حساب العميل',
    this.state,
    this.claimsGateway,
    this.batchGateway,
    this.amendmentGateway,
    this.ledgerGateway,
    this.creditGateway,
    this.merchantNames = const {},
    this.publicStores = const [],
    this.studioPosts = const [],
    this.bookings = const [],
    this.bookingGateway,
    this.onLogout,
  });

  final bool isDark;
  final VoidCallback onToggleTheme;
  final String? customerId;
  final bool verifiedSession;
  final Future<String> Function()? loadCustomerContactPhone;
  final String customerName;
  final AppState? state;
  final Fin08ClaimsGateway? claimsGateway;
  final Fin14BatchGateway? batchGateway;
  final Fin15AmendmentGateway? amendmentGateway;
  final Fin13LedgerGateway? ledgerGateway;
  final Fin16CreditGateway? creditGateway;
  final Map<String, String> merchantNames;
  final List<CustomerPublicStore> publicStores;
  final List<CustomerStudioPost> studioPosts;
  final List<CustomerBooking> bookings;
  final BookingGateway? bookingGateway;
  final VoidCallback? onLogout;

  @override
  State<CustomerAppShell> createState() => _CustomerAppShellState();
}

class _CustomerAppShellState extends State<CustomerAppShell> {
  late final AppState _state = widget.state ?? AppState();
  late final bool _ownsState = widget.state == null;
  FinancialSyncController? _cycle;
  final _navigator = GlobalKey<NavigatorState>();
  int _selectedIndex = 0;
  bool _studioOpened = false;

  bool get _canViewPrivateData =>
      widget.verifiedSession && (widget.customerId?.trim().isNotEmpty ?? false);

  Map<String, String> _merchantNames = const {};
  late List<CustomerBooking> _bookings =
      List<CustomerBooking>.from(widget.bookings);
  late List<CustomerPublicStore> _publicStores =
      List<CustomerPublicStore>.from(widget.publicStores);
  Object? _loadError;
  bool _loading = false;
  bool _bookingsLoading = false;
  bool _publicStoresLoading = false;
  String? _bookingsError;
  String? _publicStoresError;

  @override
  void initState() {
    super.initState();
    _ensureVerifiedCustomerInState();
    if (_ownsState &&
        _canViewPrivateData &&
        widget.claimsGateway is Fin08HttpClaimsGateway) {
      _cycle = FinancialSyncController(
          gateway: widget.claimsGateway as Fin08HttpClaimsGateway,
          state: _state,
          subject: widget.customerId!,
          merchant: false);
      _cycle!.addListener(_applyCycle);
    }
    if (_ownsState && _canViewPrivateData && widget.claimsGateway != null) {
      _loadProjection();
    }
    if (_ownsState && _canViewPrivateData && widget.bookingGateway != null) {
      _loadBookings();
    }
    if (_canViewPrivateData && widget.bookingGateway != null) {
      _loadPublicStores();
    }
  }

  void _ensureVerifiedCustomerInState() {
    final id = widget.customerId;
    if (!_canViewPrivateData || id == null) return;
    if (_state.customers.value.any((c) => c.id == id)) return;
    final now = DateTime.now();
    _state.customers.value = List.unmodifiable([
      ..._state.customers.value,
      CustomerModel(
        id: id,
        name: widget.customerName,
        phone: '',
        primaryCurrency: CurrencyCode.yer,
        createdAt: now,
        updatedAt: now,
      ),
    ]);
  }

  void _applyCycle() {
    if (!mounted || _cycle == null) return;
    setState(() {
      _merchantNames = Map.unmodifiable({
        ...widget.merchantNames,
        for (final c in _cycle!.contacts.values)
          c['merchant_id'] as String: c['merchant_name'] as String
      });
      _loadError = _cycle!.error;
    });
  }

  Future<void> _loadProjection() async {
    final gateway = widget.claimsGateway;
    final customerId = widget.customerId;
    if (!_canViewPrivateData || gateway == null || customerId == null) return;
    if (_loading) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      if (_cycle != null) {
        await _cycle!.start();
        _applyCycle();
        return;
      }
      final projection = await Fin08CustomerProjectionLoader(
        customerId: customerId,
        claimsGateway: gateway,
        ledgerGateway: widget.ledgerGateway,
      ).load();
      if (!mounted) return;
      _state.relationships.value = projection.relationships;
      _state.movements.value = projection.movements;
      setState(() {
        _merchantNames = Map.unmodifiable({
          ...widget.merchantNames,
          ...projection.merchantNames,
        });
      });
      await _loadBookings();
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _bookingStatusLabel(String value) => switch (value) {
        'awaiting_confirmation' => 'بانتظار التأكيد',
        'confirmed' => 'مؤكد',
        'preparing' => 'قيد التجهيز',
        'ready' => 'جاهز للاستلام',
        'collected' => 'تم الاستلام',
        'cancelled' => 'ملغي',
        _ => value,
      };

  CustomerBooking _customerBooking(BookingRecord booking) => CustomerBooking(
        id: booking.id,
        merchantName: booking.merchantName,
        description:
            '${booking.item} • ${booking.bundles} ربطة • ${booking.pickupTime}',
        createdAt: booking.createdAt,
        pickupDay: booking.bookingDay,
        status: booking.status == 'awaiting_confirmation' &&
                booking.createdByRole == ParticipantRole.customer
            ? 'بانتظار اعتماد التاجر' : _bookingStatusLabel(booking.status),
        offerQuantity: booking.status == 'awaiting_confirmation' &&
                booking.createdByRole == ParticipantRole.merchant
            ? booking.bundles : null,
        offerUnitPrice: booking.unitPrice,
        currency: booking.currency,
        debtStatus: booking.debtStatus,
      );

  Future<void> _loadBookings() async {
    final gateway = widget.bookingGateway;
    if (gateway == null || !_canViewPrivateData || _bookingsLoading) return;
    setState(() {
      _bookingsLoading = true;
      _bookingsError = null;
    });
    try {
      final loaded = <BookingRecord>[];
      String? cursor;
      var pages = 0;
      do {
        final page = await gateway.customerBookings(
          cursor: cursor,
          limit: 100,
        );
        loaded.addAll(page.items);
        cursor = page.nextCursor;
        pages++;
      } while (cursor != null && pages < 10);
      if (!mounted) return;
      setState(() {
        _bookings = loaded.map(_customerBooking).toList(growable: false);
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _bookingsError = error is Fin08ApiError
              ? error.message
              : 'تعذر تحميل حجوزاتك من الخادم.';
        });
      }
    } finally {
      if (mounted) setState(() => _bookingsLoading = false);
    }
  }

  Future<void> _confirmBooking(String id, int bundles) async {
    final gateway = widget.bookingGateway;
    if (gateway is! BookingFulfillmentGateway || !_canViewPrivateData) return;
    final confirmed = await (gateway as BookingFulfillmentGateway)
        .confirmCustomerBooking(id, bundles);
    if (!mounted) return;
    setState(() => _bookings = [
      for (final b in _bookings) b.id == id ? _customerBooking(confirmed) : b,
    ]);
    await _loadBookings();
  }

  Future<void> _loadPublicStores() async {
    final gateway = widget.bookingGateway;
    if (gateway == null || !_canViewPrivateData || _publicStoresLoading) return;
    setState(() {
      _publicStoresLoading = true;
      _publicStoresError = null;
    });
    try {
      final stores = await gateway.customerPublicStores();
      if (!mounted) return;
      setState(() {
        _publicStores =
            stores.map(CustomerPublicStore.fromSummary).toList(growable: false);
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _publicStoresError = error is Fin08ApiError
              ? error.message
              : 'تعذر تحميل دليل المتاجر من الخادم.';
        });
      }
    } finally {
      if (mounted) setState(() => _publicStoresLoading = false);
    }
  }

  String _loadErrorText(Object error) => error is Fin08ApiError
      ? error.message
      : 'تعذر تحميل بيانات حسابك من الخادم. لم تُعرض أي بيانات تجريبية.';

  @override
  void dispose() {
    _cycle?.removeListener(_applyCycle);
    _cycle?.dispose();
    if (_ownsState) _state.dispose();
    super.dispose();
  }

  void _notifications({MaqwatiNotificationEvent? booking}) {
    final gateway = widget.claimsGateway;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => MaqwatiNotificationsSheet(
        gateway: _canViewPrivateData && gateway is NotificationInboxGateway
            ? gateway as NotificationInboxGateway
            : null,
        events: _canViewPrivateData
            ? [
                if (booking != null) booking,
                ...financialNotificationEvents(_state.financialPreview.value),
              ]
            : const [],
      ),
    );
  }

  void _settings() {
    // Show only the authenticated customer's own profile. Preview must
    // never populate the settings sheet with another customer's data.
    CustomerModel? profile;
    if (_canViewPrivateData) {
      for (final customer in _state.customers.value) {
        if (customer.id == widget.customerId) {
          profile = customer;
          break;
        }
      }
    }
    final addressValue = profile?.profileData['address'];
    AccountSettingsSheet.open(
      context,
      accountName: profile?.name ?? widget.customerName,
      roleLabel: 'العميل',
      onOpenCustomerCode: _canViewPrivateData && widget.loadCustomerContactPhone != null
          ? () => showMyCustomerContactQr(context, widget.loadCustomerContactPhone!)
          : null,
      onOpenWorkspaces: widget.claimsGateway is Fin08HttpClaimsGateway
          ? () => _navigator.currentState!.push(MaterialPageRoute<void>(
              builder: (_) => StaffHubScreen(
                  gateway: widget.claimsGateway as Fin08HttpClaimsGateway)))
          : null,
      onOpenEngagement: widget.claimsGateway is Fin08HttpClaimsGateway
          ? () => _navigator.currentState!.push(MaterialPageRoute<void>(
              builder: (_) => EngagementHubScreen(
                  gateway: widget.claimsGateway as Fin08HttpClaimsGateway)))
          : null,
      onOpenSubscriptions: widget.claimsGateway is Fin08HttpClaimsGateway
          ? () => _navigator.currentState!.push(MaterialPageRoute<void>(
              builder: (_) => SubscriptionsScreen(
                  gateway: widget.claimsGateway as Fin08HttpClaimsGateway)))
          : null,
      phone: profile?.phone,
      address: addressValue is String ? addressValue : null,
      onChangeTheme: widget.onToggleTheme,
      onLogout: widget.onLogout,
    );
  }

  Future<void> _openClaims() async {
    final gateway = widget.claimsGateway;
    if (!_canViewPrivateData || gateway == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:
            Text('مراجعة الديون تتطلب حساباً موثقاً واتصالاً آمناً بالخادم.'),
      ));
      return;
    }
    await _navigator.currentState!.push<void>(MaterialPageRoute<void>(
      builder: (_) => Fin08CustomerClaimsScreen(
        gateway: gateway,
        batchGateway: widget.batchGateway,
        amendmentGateway: widget.amendmentGateway,
      ),
    ));
    if (mounted) await _loadProjection();
  }

  Future<void> _openRelationships() async {
    final gateway = widget.claimsGateway;
    if (!_canViewPrivateData || gateway == null) return;
    await _navigator.currentState!.push<void>(MaterialPageRoute<void>(
      builder: (_) => Fin08CustomerRelationshipsScreen(
        gateway: gateway,
        onOpenLedger: (relationship) =>
            _openRelationshipLedger(relationship.id),
      ),
    ));
    if (mounted) await _loadProjection();
  }

  @override
  Widget build(BuildContext context) => SubscriptionNotificationsHost(
      navigatorKey: _navigator,
      gateway: widget.claimsGateway is Fin08HttpClaimsGateway
          ? widget.claimsGateway as Fin08HttpClaimsGateway
          : null,
      child: MaqwatiIncomingNotificationHost(
        event: _canViewPrivateData
            ? financialNotificationEvent(_cycle?.latestLiveNotification)
            : null,
        bookingGateway: _canViewPrivateData &&
                widget.bookingGateway is BookingArrivalsGateway
            ? widget.bookingGateway as BookingArrivalsGateway
            : null,
        bookingRole: ParticipantRole.customer,
        bookingScope: _canViewPrivateData ? widget.customerId : null,
        onOpen: (event) => _notifications(
            booking: event.category == 'حجز' ? event : null),
        child: _buildWorkspace(context),
      ));

  Widget _buildWorkspace(BuildContext context) {
    return WorkspaceScaffold(
      navigatorKey: _navigator,
      navigationToken: _selectedIndex,
      bottomBar: AppBottomBar.customer(
        selectedIndex: _selectedIndex,
        onSelect: (index) {
          _navigator.currentState!.popUntil((route) => route.isFirst);
          setState(() {
            _selectedIndex = index;
            if (index == 2) _studioOpened = true;
          });
        },
      ),
      page: PopScope(
        canPop: _selectedIndex == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _selectedIndex != 0) {
            setState(() => _selectedIndex = 0);
          }
        },
        child: Column(children: [
        AppTopBar(
          isDark: widget.isDark,
          accountName: widget.customerName,
          onSettingsTap: _settings,
          onNotificationsTap: _notifications,
          onThemeTap: widget.onToggleTheme,
          onBack: _selectedIndex == 0 ? null : () => setState(() => _selectedIndex = 0),
        ),
        if (!_canViewPrivateData) const _PreviewNotice(),
        FinancialOfflineBanner(state: _state),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        if (_loadError != null)
          _CustomerProjectionError(
            message: _loadErrorText(_loadError!),
            onRetry: _loading ? null : _loadProjection,
          ),
        Expanded(
          child: IndexedStack(
            index: _selectedIndex,
            children: [
              CustomerHomeScreen(
                state: _state,
                customerId: _canViewPrivateData ? widget.customerId : null,
                merchantNames: _merchantNames,
                onOpenMovements: () => setState(() => _selectedIndex = 1),
                onOpenMerchants: _canViewPrivateData && widget.claimsGateway != null
                    ? _openRelationships
                    : () => setState(() => _selectedIndex = 3),
                onReviewClaims: _openClaims,
                onRefresh: _loadProjection,
              ),
              CustomerMovementsScreen(
                state: _state,
                customerId: _canViewPrivateData ? widget.customerId : null,
                merchantNames: _merchantNames,
                onReviewClaims: _openClaims,
                onOpenLedger: _openRelationshipLedger,
                onRefresh: _loadProjection,
              ),
              // IndexedStack lays out even hidden children. Defer the feed
              // until first entry while preserving its tab on later visits.
              if (_studioOpened)
                CustomerStudioScreen(
                  posts: widget.studioPosts,
                  onOpenMerchant: _openStudioMerchant,
                  bookings: _bookings,
                  verifiedSession: _canViewPrivateData,
                  bookingsLoading: _bookingsLoading,
                  bookingsError: _bookingsError,
                  onRefreshBookings:
                      widget.bookingGateway == null ? null : _loadBookings,
                  onConfirmBooking:
                      widget.bookingGateway is BookingFulfillmentGateway &&
                              _canViewPrivateData
                          ? _confirmBooking
                          : null,
                )
              else
                const SizedBox.shrink(),
              CustomerMerchantsScreen(
                state: _state,
                customerId: _canViewPrivateData ? widget.customerId : null,
                merchantNames: _merchantNames,
                onReviewClaims: _openClaims,
                onReviewRelationships:
                    widget.claimsGateway == null || !_canViewPrivateData
                        ? null
                        : _openRelationships,
                onOpenMerchant: _openMerchantAccount,
                onRefresh: _loadProjection,
              ),
              CustomerDiscoverScreen(
                stores: _publicStores,
                loading: _publicStoresLoading,
                error: _publicStoresError,
                onRefresh: _loadPublicStores,
                state: _state,
                customerId: _canViewPrivateData ? widget.customerId : null,
                onOpenStore: (store) => _navigator.currentState!.push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => CustomerPublicStoreDetailsScreen(
                      store: store,
                      state: _state,
                      customerId:
                          _canViewPrivateData ? widget.customerId : null,
                      bookingGateway: widget.bookingGateway,
                      onBookingCreated: _loadBookings,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        ]),
      ),
    );
  }

  void _openRelationshipLedger(String relationshipId) {
    final gateway = widget.ledgerGateway;
    final id = widget.customerId;
    if (!_canViewPrivateData || gateway == null || id == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('دفتر العلاقة يتطلب جلسة موثقة واتصالاً آمناً بالخادم.'),
      ));
      return;
    }
    _navigator.currentState!
        .push<void>(MaterialPageRoute<void>(
      builder: (_) => Fin13RelationshipLedgerScreen(
        gateway: gateway,
        relationshipId: relationshipId,
        actorId: id,
        role: ParticipantRole.customer,
        batchGateway: widget.batchGateway,
        amendmentGateway: widget.amendmentGateway,
        creditGateway: widget.creditGateway,
      ),
    ))
        .then((_) {
      if (mounted) _loadProjection();
    });
  }

  void _openStudioMerchant(CustomerStudioPost post) {
    final customerId = widget.customerId;
    if (_canViewPrivateData &&
        _state.relationships.value.any((r) =>
            r.customerId == customerId &&
            r.merchantId == post.merchantId &&
            r.status == RelationshipStatus.approved)) {
      _openMerchantAccount(post.merchantId);
      return;
    }
    for (final store in _publicStores) {
      if (store.merchantId != post.merchantId) continue;
      _navigator.currentState!.push<void>(MaterialPageRoute<void>(
        builder: (_) => CustomerPublicStoreDetailsScreen(
          store: store,
          state: _state,
          customerId: _canViewPrivateData ? customerId : null,
          bookingGateway: widget.bookingGateway,
          onBookingCreated: _loadBookings,
        ),
      ));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('صفحة هذا التاجر غير متاحة الآن.')),
    );
  }

  void _openMerchantAccount(String merchantId) {
    final id = widget.customerId;
    if (id == null) return;
    final relation = _state.relationships.value.where((r) =>
        r.customerId == id &&
        r.merchantId == merchantId &&
        r.status == RelationshipStatus.approved);
    if (relation.isEmpty) return;
    final relationId = relation.first.id;
    CustomerPublicStore? store;
    for (final candidate in _publicStores) {
      if (candidate.merchantId == merchantId) {
        store = candidate;
        break;
      }
    }
    final merchantName = _merchantNames[merchantId] ?? 'التاجر';
    _navigator.currentState!.push<void>(MaterialPageRoute<void>(
      builder: (_) => CustomerMerchantStoreScreen(
        state: _state,
        customerId: id,
        merchantId: merchantId,
        merchantName: merchantName,
        relationshipId: relationId,
        store: store,
        bookingGateway: widget.bookingGateway,
        ledgerGateway: widget.ledgerGateway,
        studioPosts: widget.studioPosts
            .where((p) => p.merchantId == merchantId)
            .toList(),
        onOpenStatement: () {
          final ledger = widget.ledgerGateway;
          if (_canViewPrivateData && ledger != null) {
            _openRelationshipLedger(relationId);
            return;
          }
          _navigator.currentState!.push<void>(MaterialPageRoute<void>(
            builder: (_) => CustomerMerchantAccountScreen(
              state: _state,
              customerId: id,
              merchantId: merchantId,
              merchantName: merchantName,
            ),
          ));
        },
        onBookingCreated: _loadBookings,
      ),
    ));
  }
}

class _PreviewNotice extends StatelessWidget {
  const _PreviewNotice();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
          color: c.pale,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: c.cardBorder)),
      child: Row(children: [
        Icon(Icons.visibility_outlined, size: 16, color: c.petrol),
        const SizedBox(width: 7),
        Expanded(
            child: Text(
                'معاينة واجهات العميل — لا تعرض بيانات أو أرصدة حقيقية.',
                style: TextStyle(
                    color: c.petrol,
                    fontSize: 10,
                    fontWeight: FontWeight.w700))),
      ]),
    );
  }
}

class _CustomerProjectionError extends StatelessWidget {
  const _CustomerProjectionError({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      key: const Key('customer_projection_error'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: c.danger.withValues(alpha: .35))),
      child: Row(children: [
        Icon(Icons.cloud_off_outlined, size: 17, color: c.danger),
        const SizedBox(width: 7),
        Expanded(
            child: Text(message,
                style: TextStyle(
                    color: c.danger,
                    fontSize: 10,
                    fontWeight: FontWeight.w700))),
        if (onRetry != null)
          TextButton(
              key: const Key('customer_projection_retry'),
              onPressed: onRetry,
              child: const Text('إعادة المحاولة')),
      ]),
    );
  }
}

class CustomerHomeScreen extends StatelessWidget {
  const CustomerHomeScreen({
    super.key,
    required this.state,
    required this.customerId,
    required this.merchantNames,
    required this.onOpenMovements,
    required this.onOpenMerchants,
    required this.onReviewClaims,
    this.onRefresh,
  });
  final AppState state;
  final String? customerId;
  final Map<String, String> merchantNames;
  final VoidCallback onOpenMovements;
  final VoidCallback onOpenMerchants;
  final VoidCallback onReviewClaims;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([state.movements, state.relationships,
            state.financialTotals, state.financialPreview]),
        builder: (context, _) {
          final c = context.colors;
          final id = customerId;
          final relationships = id == null
              ? <RelationshipModel>[]
              : state.relationships.value
                  .where((r) => r.customerId == id)
                  .toList();
          final reviewCount = id == null
              ? 0
              : state.movements.value
                  .where((m) =>
                      m.customerId == id &&
                      m.status == MovementStatus.pending &&
                      m.createdByRole == ParticipantRole.merchant)
                  .length;
          final content = ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 24),
              children: [
                HeroCarousel(load: state.financialGateway?.homeBanners),
                const SizedBox(height: 16),
                HomeCurrencySummary(
                  title: 'ملخص الحسابات',
                  figures: {
                    if (id != null)
                      for (final currency in CurrencyCode.values)
                        currency: _customerCurrencyFigures(state, id, currency),
                  },
                  unavailableMessage: id == null
                      ? 'الرصيد يتطلب تسجيل دخول موثق'
                      : 'الرصيد غير متاح',
                ),
                const SizedBox(height: 16),
                if (state.financialGateway != null)
                  FinancialQueuePreview(
                    state: state,
                    onOpenLegacyClaims: onReviewClaims,
                  )
                else ...[
                  HomeQueueCard(
                    icon: Icons.fact_check_outlined,
                    title: 'تحتاج إلى مراجعتك',
                    subtitle: id == null
                        ? 'تظهر طلبات الديون بعد تسجيل الدخول الموثق.'
                        : reviewCount == 0
                            ? 'لا توجد عمليات بانتظار موافقتك.'
                            : '$reviewCount عملية بانتظار قرارك المستقل.',
                    count: id == null ? null : reviewCount,
                    onTap: onReviewClaims,
                    keyValue: 'customer_review_claims',
                  ),
                  const SizedBox(height: 9),
                  HomeQueueCard(
                    icon: Icons.hourglass_top_rounded,
                    title: 'في انتظار موافقة التجار',
                    subtitle: 'عرض العمليات التي تنتظر قرار التاجر.',
                    onTap: onOpenMovements,
                    keyValue: 'customer_home_waiting',
                  ),
                  const SizedBox(height: 9),
                  HomeQueueCard(
                    icon: Icons.handshake_outlined,
                    title: 'طلبات ارتباط التجار',
                    subtitle: id == null
                        ? 'راجع التاجر ووافق على العلاقة بصورة مستقلة عن الديون.'
                        : '${relationships.where((r) => r.status == RelationshipStatus.pending).length} طلب ارتباط معلق.',
                    onTap: onOpenMerchants,
                    keyValue: 'customer_open_merchants',
                  ),
                ],
                const SizedBox(height: 16),
                AppSurface(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('كيف يظهر الرصيد؟',
                              style: TextStyle(
                                  color: c.link,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13)),
                          const SizedBox(height: 6),
                          Text(
                              'الدفعة التي يسجلها التاجر للعميل المرتبط تُعتمد عند تأكيد الخادم. الدفعات التي ترسلها تنتظر موافقة التاجر. المعلّق والمرفوض خارج الرصيد المعتمد.',
                              style: TextStyle(
                                  color: c.muted, fontSize: 11, height: 1.45)),
                        ])),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                    key: const Key('customer_home_movements'),
                    onPressed: onOpenMovements,
                    icon: const Icon(Icons.history_rounded),
                    label: const Text('عرض سجل الحركة')),
                if (id != null) ...[
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                      key: const Key('customer_home_assistant'),
                      onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                              builder: (_) => _CustomerAccountsAssistant(
                                  state: state, customerId: id))),
                      icon: const Icon(Icons.insights_outlined),
                      label: const Text('مساعد حساباتي')),
                ],
                const SizedBox(height: 6),
                Text(
                    'يتم جلب بيانات الحسابات من الخادم بعد اكتمال ربط الدخول الآمن.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.muted, fontSize: 9)),
              ]);
          final refresh = onRefresh;
          return refresh == null
              ? content
              : RefreshIndicator(onRefresh: refresh, child: content);
        },
      );
}

class _CustomerHero extends StatelessWidget {
  const _CustomerHero({required this.name, required this.subtitle});
  final String name;
  final String subtitle;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        gradient: context.premium.hero,
        borderRadius: BorderRadius.circular(22),
        boxShadow: AppColors.cardShadow,
      ),
      child: Row(children: [
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w900)),
          const SizedBox(height: 5),
          Text(subtitle,
              style: const TextStyle(
                  color: Colors.white, fontSize: 11, height: 1.45)),
        ])),
        const SizedBox(width: 10),
        Container(
            width: 49,
            height: 49,
            decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .16),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: Colors.white.withValues(alpha: .4))),
            child: const Icon(Icons.person_pin_circle_outlined,
                color: Colors.white, size: 28)),
      ]),
    );
  }
}

HomeCurrencyFigures _customerCurrencyFigures(
  AppState state,
  String? id,
  CurrencyCode currency, {
  String? merchantId,
}) {
  final customerMovements = id != null
      ? state.movements.value
          .where((m) =>
              m.customerId == id &&
              (merchantId == null || m.merchantId == merchantId) &&
              m.currency == currency)
          .toList()
      : <MovementModel>[];
  final approvedRelationshipMovements = customerMovements
      .where((m) => state.relationships.value.any((r) =>
          r.id == m.relationshipId &&
          r.status == RelationshipStatus.approved))
      .toList();
  final authoritative = state.serverTotals(currency, peer: merchantId);
  final debt = authoritative?.approvedDebts ??
      (id == null
          ? Decimal.zero
          : MovementCalculator.approvedDebts(
              approvedRelationshipMovements,
              customerId: id,
              currency: currency));
  final payment = authoritative?.approvedPayments ??
      (id == null
          ? Decimal.zero
          : MovementCalculator.approvedPayments(
              approvedRelationshipMovements,
              customerId: id,
              currency: currency));
  // Pending claims remain visible even while the relationship itself is pending.
  final pending = authoritative?.pendingDebts ??
      (id == null
          ? Decimal.zero
          : MovementCalculator.pendingTotal(customerMovements,
              customerId: id, currency: currency));
  return HomeCurrencyFigures(debt: debt, payment: payment, pending: pending);
}

class _CustomerBalanceCard extends StatelessWidget {
  const _CustomerBalanceCard(
      {required this.state,
      required this.customerId,
      required this.currency,
      this.merchantId});
  final AppState state;
  final String? customerId;
  final CurrencyCode currency;
  final String? merchantId;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([state.movements, state.relationships,
            state.financialTotals, state.financialPreview]),
        builder: (context, _) {
          final c = context.colors;
          final id = customerId;
          final color = switch (currency) {
            CurrencyCode.yer => c.petrol,
            CurrencyCode.sar => c.cyan,
            CurrencyCode.usd => c.muted
          };
          final figures =
              _customerCurrencyFigures(state, id, currency, merchantId: merchantId);
          final balance = figures.balance;
          final pending = figures.pending;
          return Container(
            key: Key('customer_balance_${currency.name}'),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
            decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: c.cardBorder)),
            child: Row(children: [
              Container(
                  width: 37,
                  height: 37,
                  decoration: BoxDecoration(
                      color: color.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(12)),
                  child: Icon(Icons.account_balance_wallet_outlined,
                      color: color, size: 20)),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(currency.name.toUpperCase(),
                        style: TextStyle(
                            color: c.muted,
                            fontSize: 10,
                            fontWeight: FontWeight.w800)),
                    Text(
                        id == null
                            ? 'يتطلب حساباً موثقاً'
                            : 'الرصيد المشترك المعتمد',
                        style: TextStyle(
                            color: c.text,
                            fontWeight: FontWeight.w800,
                            fontSize: 11)),
                  ])),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(
                    id == null
                        ? '—'
                        : '${FinanceDisplay.amount(balance)} ${FinanceDisplay.currencySymbol(currency)}',
                    style: TextStyle(
                        color: c.petrol,
                        fontWeight: FontWeight.w900,
                        fontSize: 13)),
                if (id != null)
                  Text('معلق: ${FinanceDisplay.amount(pending)}',
                      style: TextStyle(color: c.pendingText, fontSize: 9)),
              ]),
            ]),
          );
        },
      );
}

class CustomerMovementsScreen extends StatefulWidget {
  const CustomerMovementsScreen(
      {super.key,
      required this.state,
      required this.customerId,
      required this.merchantNames,
      required this.onReviewClaims,
      required this.onOpenLedger,
      this.onRefresh});
  final AppState state;
  final String? customerId;
  final Map<String, String> merchantNames;
  final VoidCallback onReviewClaims;
  final ValueChanged<String> onOpenLedger;
  final Future<void> Function()? onRefresh;
  @override
  State<CustomerMovementsScreen> createState() =>
      _CustomerMovementsScreenState();
}

class _CustomerMovementsScreenState extends State<CustomerMovementsScreen> {
  FinancialRecordsPager? _pager;
  late DateTime _from, _to;
  bool _limitHistoryToReportDates = false;

  @override
  void initState() {
    super.initState();
    final today = clock.now();
    _from = DateTime(today.year, today.month, 1);
    _to = DateTime(today.year, today.month, today.day);
    if (widget.state.financialGateway != null) {
      _pager = FinancialRecordsPager(widget.state)..addListener(_pageChanged);
    }
  }

  Future<void> _chooseReportDate({required bool isStart}) async {
    final date = await showDatePicker(
      context: context,
      initialDate: isStart ? _from : _to,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: isStart ? 'تاريخ البداية' : 'تاريخ النهاية',
    );
    if (!mounted || date == null) return;
    setState(() {
      _limitHistoryToReportDates = true;
      if (isStart) {
        _from = date;
        if (_to.isBefore(date)) _to = date;
      } else {
        _to = date;
        if (_from.isAfter(date)) _from = date;
      }
    });
  }

  void _pageChanged(){if(mounted)setState((){});}
  @override
  void dispose(){_pager?.removeListener(_pageChanged);_pager?.dispose();super.dispose();}
  CurrencyCode? _currency;
  MovementStatus? _status;
  MovementType? _type;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    _pager?.filters({
      if (_limitHistoryToReportDates) ...{
        'from': movementReportDate(_from),
        'to': movementReportDate(_to),
      },
      if (_currency != null) 'currency': _currency!.name.toUpperCase(),
      if (_status != null)
        'status': _status == MovementStatus.cancelled
            ? 'superseded'
            : _status!.name,
      if (_type != null) 'type': _type!.name,
      if (_query.isNotEmpty) 'search': _query,
    });
    return AnimatedBuilder(
        animation: Listenable.merge(
            [widget.state.movements, widget.state.relationships]),
        builder: (context, _) {
          final c = context.colors;
          final id = widget.customerId;
          final source = id == null
              ? <MovementModel>[]
              : (_pager?.visibleRows ?? widget.state.movements.value)
                  .where((m) {
                    if (m.customerId != id) return false;
                    if (!_limitHistoryToReportDates) return true;
                    final day = movementReportDate(m.createdAt.toUtc()
                        .add(const Duration(hours: 3)));
                    return day.compareTo(movementReportDate(_from)) >= 0 &&
                        day.compareTo(movementReportDate(_to)) <= 0;
                  })
                  .toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          final rows = source.where((m) {
            final name = (_pager?.merchantNames[m.merchantId] ?? widget.merchantNames[m.merchantId]) ?? '';
            return (_currency == null || m.currency == _currency) &&
                (_status == null || m.status == _status) &&
                (_type == null || m.type == _type) &&
                ('${name.toLowerCase()} ${m.description ?? ''} ${m.id}'
                    .contains(_query.toLowerCase()));
          }).toList();
          final relationshipIds =
              widget.state.relationships.value.map((r) => r.id).toSet();
          final reviewRelationships = rows
              .where((m) =>
                  m.status == MovementStatus.pending &&
                  m.createdByRole == ParticipantRole.merchant &&
                  relationshipIds.contains(m.relationshipId))
              .map((m) => m.relationshipId)
              .toSet();
          final summaryCurrencies =
              _currency == null ? CurrencyCode.values : [_currency!];
          final content = ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
              children: [
                const MaqwatiSectionHeading(title: 'الحركة', icon: Icons.receipt_long_outlined, subtitle: 'سجل الحركة'),
                if(_pager!=null&&(!_pager!.hasLoaded||_pager!.busy))const LinearProgressIndicator(),
                if(_pager?.error!=null)Text(_pager!.error.toString(),style:TextStyle(color:c.danger)),
                const SizedBox(height: 4),
                Text('حركات العلاقة المعتمدة والمعلقة، دون جمع العملات.',
                    style: TextStyle(color: c.muted, fontSize: 11)),
                if (id == null) ...[
                  const SizedBox(height: 12),
                  _CustomerEmptyCard(
                      icon: Icons.lock_outline,
                      title: 'سجل الحساب خاص',
                      body:
                          'سجّل الدخول الموثق لعرض حركات التجار المرتبطين بك.'),
                ] else ...[
                  const SizedBox(height: 12),
                  TextField(
                      key: const Key('customer_movement_search'),
                      onChanged: (v) => setState(() => _query = v.trim()),
                      decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'ابحث باسم التاجر أو البيان')),
                  const SizedBox(height: 9),
                  Wrap(spacing: 8, runSpacing: 5, children: [
                    OutlinedButton(
                      onPressed: () => _chooseReportDate(isStart: true),
                      child: Text('من: ${movementReportDate(_from)}'),
                    ),
                    OutlinedButton(
                      onPressed: () => _chooseReportDate(isStart: false),
                      child: Text('إلى: ${movementReportDate(_to)}'),
                    ),
                  ]),
                  const SizedBox(height: 9),
                  SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        _FilterChip(
                            label: 'كل العملات',
                            selected: _currency == null,
                            onTap: () => setState(() => _currency = null)),
                        for (final unit in CurrencyCode.values)
                          _FilterChip(
                              label: unit.name.toUpperCase(),
                              selected: _currency == unit,
                              onTap: () => setState(() => _currency = unit)),
                      ])),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 5, children: [
                    _FilterChip(
                        label: 'كل الحالات',
                        selected: _status == null,
                        onTap: () => setState(() => _status = null)),
                    _FilterChip(
                        label: 'معتمدة',
                        selected: _status == MovementStatus.approved,
                        onTap: () =>
                            setState(() => _status = MovementStatus.approved)),
                    _FilterChip(
                        label: 'عالقة',
                        selected: _status == MovementStatus.pending,
                        onTap: () =>
                            setState(() => _status = MovementStatus.pending)),
                    _FilterChip(
                        label: 'مرفوضة',
                        selected: _status == MovementStatus.rejected,
                        onTap: () =>
                            setState(() => _status = MovementStatus.rejected)),
                  ]),
                  const SizedBox(height: 11),
                  if(_pager==null||_pager!.hasLoaded)for (final unit in summaryCurrencies)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: AppSurface(
                            padding: const EdgeInsets.all(12),
                            child: Column(children: [
                              Align(
                                  alignment: Alignment.centerRight,
                                  child: Text(unit.name.toUpperCase(),
                                      style: TextStyle(
                                          color: c.petrol,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 10))),
                              _AmountSummaryRow(
                                  label: 'ديون معتمدة',
                                  value: _pager?.totals[unit]?.approvedDebts ?? source
                                      .where((m) =>
                                          m.currency == unit &&
                                          m.status == MovementStatus.approved &&
                                          m.type == MovementType.debt)
                                      .fold(
                                          Decimal.zero, (v, m) => v + m.amount),
                                  currency: unit),
                              _AmountSummaryRow(
                                  label: 'دفعات معتمدة',
                                  value: _pager?.totals[unit]?.approvedPayments ?? source
                                      .where((m) =>
                                          m.currency == unit &&
                                          m.status == MovementStatus.approved &&
                                          m.type == MovementType.payment)
                                      .fold(
                                          Decimal.zero, (v, m) => v + m.amount),
                                  currency: unit),
                              _AmountSummaryRow(
                                  label: 'حركات معلقة — خارج الرصيد',
                                  value: _pager?.totals[unit]?.pending ?? source
                                      .where((m) =>
                                          m.currency == unit &&
                                          m.status == MovementStatus.pending)
                                      .fold(
                                          Decimal.zero, (v, m) => v + m.amount),
                                  currency: unit,
                                  highlight: true),
                            ]))),
                  const SizedBox(height: 14),
                  Row(children: [
                    const Expanded(child: AppSectionTitle(title: 'العمليات')),
                    Text('${rows.length}',
                        style: TextStyle(color: c.muted, fontSize: 10))
                  ]),
                  const SizedBox(height: 8),
                  if (rows.isEmpty)
                    _CustomerEmptyCard(
                        icon: Icons.receipt_long_outlined,
                        title: 'لا توجد حركات مطابقة',
                        body:
                            'ستظهر هنا عمليات التجار بعد ربط حسابك ومراجعة الفلاتر.'),
                  for (final movement in rows)
                    _CustomerMovementCard(
                        movement: movement,
                        merchantName:
                            _pager?.merchantNames[movement.merchantId] ?? widget.merchantNames[movement.merchantId] ??
                                'التاجر'),
                  for (final relationId in reviewRelationships)
                    OutlinedButton.icon(
                      key: Key('customer_open_ledger_$relationId'),
                      onPressed: () => widget.onOpenLedger(relationId),
                      icon: const Icon(Icons.account_balance_outlined),
                      label: Text(
                          'مراجعة دفتر ${widget.merchantNames[source.firstWhere((m) => m.relationshipId == relationId).merchantId] ?? 'التاجر'}'),
                    ),
                  if(_pager?.cursor!=null)TextButton(onPressed:_pager!.busy?null:()=>_pager!.load(more:true),child:const Text('تحميل المزيد من الحركات')),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                      key: const Key('customer_open_claims_from_movements'),
                      onPressed: widget.onReviewClaims,
                      icon: const Icon(Icons.fact_check_outlined),
                      label: const Text('طلبات الديون السابقة')),
                  Text('الموافقة أو الرفض لا يتاحان إلا عبر الخادم الموثق.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.muted, fontSize: 9)),
                ],
              ]);
          final refresh = widget.onRefresh;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: refresh == null
                    ? content
                    : RefreshIndicator(onRefresh: refresh, child: content),
              ),
              if (id != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                  child: MovementExportButton(
                    gateway: widget.state.financialGateway,
                    from: _from,
                    to: _to,
                    currency: _currency,
                    merchant: false,
                  ),
                ),
            ],
          );
        },
      );
  }
}

class _CustomerMovementCard extends StatelessWidget {
  const _CustomerMovementCard(
      {required this.movement, required this.merchantName});
  final MovementModel movement;
  final String merchantName;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final state = switch (movement.status) {
      MovementStatus.approved => ('معتمدة', c.success),
      MovementStatus.pending => (
          movement.pendingExplanation ?? (movement.createdByRole == ParticipantRole.merchant
              ? 'تحتاج موافقتك'
              : 'بانتظار التاجر'),
          c.pendingText
        ),
      MovementStatus.rejected => ('مرفوضة', c.danger),
      MovementStatus.cancelled => ('ملغاة', c.muted)
    };
    return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: AppSurface(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              CircleAvatar(
                  radius: 19,
                  backgroundColor: c.pale,
                  child: Icon(
                      movement.type == MovementType.debt
                          ? Icons.add_card_outlined
                          : Icons.payments_outlined,
                      color: c.petrol,
                      size: 19)),
              const SizedBox(width: 9),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(merchantName,
                        style: TextStyle(
                            color: c.text,
                            fontWeight: FontWeight.w900,
                            fontSize: 12)),
                    Text(
                        '${movement.type == MovementType.debt ? 'دين' : 'تسديد'} • ${_dateLabel(movement.createdAt)}',
                        style: TextStyle(color: c.muted, fontSize: 10)),
                    if (movement.description?.isNotEmpty == true)
                      Text(movement.description!,
                          style: TextStyle(color: c.muted, fontSize: 10)),
                    Text(state.$1,
                        style: TextStyle(
                            color: state.$2,
                            fontSize: 10,
                            fontWeight: FontWeight.w800))
                  ])),
              const SizedBox(width: 5),
              Text(
                  '${FinanceDisplay.amount(movement.amount)}\n${movement.currency.name.toUpperCase()}',
                  textAlign: TextAlign.end,
                  style: TextStyle(
                      color: c.petrol,
                      fontSize: 11,
                      fontWeight: FontWeight.w900)),
            ])));
  }
}

class CustomerMerchantsScreen extends StatelessWidget {
  const CustomerMerchantsScreen(
      {super.key,
      required this.state,
      required this.customerId,
      required this.merchantNames,
      required this.onReviewClaims,
      required this.onReviewRelationships,
      required this.onOpenMerchant,
      this.onRefresh});
  final AppState state;
  final String? customerId;
  final Map<String, String> merchantNames;
  final VoidCallback onReviewClaims;
  final VoidCallback? onReviewRelationships;
  final ValueChanged<String> onOpenMerchant;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([state.relationships, state.movements]),
        builder: (context, _) {
          final c = context.colors;
          final id = customerId;
          final relationships = id == null
              ? <RelationshipModel>[]
              : state.relationships.value
                  .where((r) => r.customerId == id)
                  .toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          final content = ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
              children: [
                const MaqwatiSectionHeading(title: 'التجار', icon: Icons.people_alt_outlined, subtitle: 'التجار وحساباتك'),
                const SizedBox(height: 5),
                Text('العلاقة التجارية مستقلة عن اعتماد كل دين أو دفعة.',
                    style: TextStyle(color: c.muted, fontSize: 11)),
                if (id == null) ...[
                  const SizedBox(height: 13),
                  _CustomerEmptyCard(
                      icon: Icons.lock_outline,
                      title: 'قائمة التجار خاصة',
                      body:
                          'تظهر علاقاتك وطلبات الارتباط بعد تسجيل الدخول الموثق.'),
                ] else ...[
                  const SizedBox(height: 10),
                  if (onReviewRelationships != null)
                    OutlinedButton.icon(
                        key: const Key('customer_review_relationships'),
                        onPressed: onReviewRelationships,
                        icon: const Icon(Icons.handshake_outlined),
                        label: const Text('مراجعة طلبات الارتباط')),
                  OutlinedButton.icon(
                      key: const Key('customer_review_past_claims'),
                      onPressed: onReviewClaims,
                      icon: const Icon(Icons.fact_check_outlined),
                      label: const Text('مراجعة الديون والدفعات السابقة')),
                  const SizedBox(height: 12),
                  if (relationships.isEmpty)
                    _CustomerEmptyCard(
                        icon: Icons.storefront_outlined,
                        title: 'لا توجد علاقات تجارية بعد',
                        body:
                            'المتاجر التي تزورها في «اكتشف» لا تنشئ علاقة مالية تلقائياً.'),
                  for (final relation in relationships)
                    _RelationshipCard(
                        relation: relation,
                        merchantName:
                            merchantNames[relation.merchantId] ?? 'التاجر',
                        onOpen: relation.status == RelationshipStatus.approved
                            ? () => onOpenMerchant(relation.merchantId)
                            : null),
                ],
              ]);
          final refresh = onRefresh;
          return refresh == null
              ? content
              : RefreshIndicator(onRefresh: refresh, child: content);
        },
      );
}

class _RelationshipCard extends StatelessWidget {
  const _RelationshipCard(
      {required this.relation, required this.merchantName, this.onOpen});
  final RelationshipModel relation;
  final String merchantName;
  final VoidCallback? onOpen;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (label, color) = switch (relation.status) {
      RelationshipStatus.approved => ('علاقة معتمدة', c.success),
      RelationshipStatus.pending => (
          'بانتظار قرارك أو قرار التاجر',
          c.pendingText
        ),
      RelationshipStatus.rejected => ('علاقة مرفوضة', c.danger),
      RelationshipStatus.cancelled => ('علاقة ملغاة', c.muted),
      RelationshipStatus.suspended => ('علاقة موقوفة', c.danger)
    };
    return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: AppSurface(
            key: Key('customer_relation_${relation.id}'),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    CircleAvatar(
                        backgroundColor: c.pale,
                        child:
                            Icon(Icons.storefront_outlined, color: c.petrol)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(merchantName,
                              style: TextStyle(
                                  color: c.text, fontWeight: FontWeight.w900)),
                          Text(label,
                              style: TextStyle(
                                  color: color,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800))
                        ]))
                  ]),
                  if (onOpen != null) ...[
                    const SizedBox(height: 9),
                    OutlinedButton(
                        key: Key('customer_enter_store_${relation.id}'),
                        onPressed: onOpen,
                        child: const Text('دخول المتجر'))
                  ],
                  if (relation.status == RelationshipStatus.pending)
                    Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Text(
                            'قبول العلاقة لا يعني اعتماد أي عملية مالية.',
                            style: TextStyle(color: c.muted, fontSize: 10))),
                ])));
  }
}

class CustomerMerchantStoreScreen extends StatefulWidget {
  const CustomerMerchantStoreScreen(
      {super.key,
      required this.state,
      required this.customerId,
      required this.merchantId,
      required this.merchantName,
      required this.studioPosts,
      this.relationshipId,
      this.store,
      this.bookingGateway,
      this.ledgerGateway,
      this.onOpenStatement,
      this.onBookingCreated});
  final AppState state;
  final String customerId;
  final String merchantId;
  final String merchantName;
  final String? relationshipId;
  final CustomerPublicStore? store;
  final BookingGateway? bookingGateway;
  final Fin13LedgerGateway? ledgerGateway;
  final List<CustomerStudioPost> studioPosts;
  final VoidCallback? onOpenStatement;
  final VoidCallback? onBookingCreated;

  @override
  State<CustomerMerchantStoreScreen> createState() =>
      _CustomerMerchantStoreScreenState();
}

class _CustomerMerchantStoreScreenState
    extends State<CustomerMerchantStoreScreen> {
  CustomerPublicStore? _store;
  BookingIntakeSettings? _settings;
  Fin13Policy? _policy;
  bool _loading = false;
  bool _storeLoading = false;
  bool _policyLoading = false;
  bool _policyBusy = false;
  String? _error;
  String? _storeError;
  String? _policyError;

  @override
  void initState() {
    super.initState();
    _store = widget.store;
    _settings = widget.store?.bookingSettings;
    if (widget.bookingGateway != null) {
      _loadSettings();
      _loadStorefront();
    }
    if (widget.ledgerGateway != null && widget.relationshipId != null) {
      _loadPolicy();
    }
  }

  Future<void> _loadStorefront() async {
    final gateway = widget.bookingGateway;
    if (gateway == null) return;
    setState(() {
      _storeLoading = true;
      _storeError = null;
    });
    try {
      final record =
          await gateway.customerMerchantStorefront(widget.merchantId);
      if (!mounted) return;
      setState(() {
        _store = CustomerPublicStore.fromRecord(
          record,
          fallbackName: widget.merchantName,
          bookingSettings: _settings,
          acceptsBookings: _settings?.enabled ?? true,
        );
        _storeLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _storeLoading = false;
        _storeError = error is Fin08ApiError
            ? error.message
            : 'تعذر تحميل بيانات واجهة المتجر.';
      });
    }
  }

  Future<void> _loadPolicy() async {
    final gateway = widget.ledgerGateway;
    final relationshipId = widget.relationshipId;
    if (gateway == null || relationshipId == null) return;
    setState(() {
      _policyLoading = true;
      _policyError = null;
    });
    try {
      final policy = await gateway.policy(relationshipId);
      if (!mounted) return;
      setState(() {
        _policy = policy;
        _policyLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _policyLoading = false;
        _policyError = error is Fin08ApiError
            ? error.message
            : 'تعذر تحميل حالة اعتماد الديون التلقائي.';
      });
    }
  }

  Future<void> _setAutoDebt(bool enabled) async {
    if (_policyBusy || widget.ledgerGateway == null) return;
    final relationshipId = widget.relationshipId;
    if (relationshipId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(enabled
            ? 'تفعيل اعتماد ديون هذا التاجر تلقائياً؟'
            : 'إيقاف اعتماد الديون التلقائي؟'),
        content: const Text(
            'يسري هذا الخيار على ديون هذا التاجر الجديدة فقط، ولا يشمل الديون السابقة أو الدفعات.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء')),
          FilledButton(
              key: const Key('customer_store_auto_debt_confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تأكيد')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _policyBusy = true);
    try {
      final policy = await widget.ledgerGateway!
          .setPolicy(relationshipId, enabled: enabled);
      if (!mounted) return;
      setState(() => _policy = policy);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(policy.enabled
              ? 'فُعّل اعتماد الديون التلقائي للديون الجديدة.'
              : 'أُوقف اعتماد الديون التلقائي.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is Fin08ApiError
              ? error.message
              : 'تعذر تحديث حالة اعتماد الديون.')));
    } finally {
      if (mounted) setState(() => _policyBusy = false);
    }
  }

  Future<void> _loadSettings() async {
    final gateway = widget.bookingGateway;
    if (gateway == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final record =
          await gateway.customerMerchantBookingSettings(widget.merchantId);
      if (!mounted) return;
      setState(() {
        _settings = BookingIntakeSettings(
          enabled: record.enabled,
          allDay: record.allDay,
          opensAtMinute: record.opensAtMinute,
          closesAtMinute: record.closesAtMinute,
        );
        _store = _store?.copyWith(
          acceptsBookings: record.enabled,
          bookingSettings: _settings,
        );
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is Fin08ApiError
            ? error.message
            : 'تعذر تحميل إعدادات الحجز من الخادم.';
      });
    }
  }

  Future<void> _book() async {
    final settings = _settings;
    if (settings == null || !settings.enabled) return;
    BookingRecord? saved;
    final completed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.colors.card,
      builder: (_) => ClientStoreBookingSheet(
        merchantId: widget.merchantId,
        customerId: widget.customerId,
        intakeSettings: settings,
        customers: widget.state.customers.value,
        relationships: widget.state.relationships.value,
        onAuthenticatedSubmit: widget.bookingGateway == null
            ? null
            : (request) async {
                try {
                  saved = await widget.bookingGateway!.createCustomerBooking(
                    merchantId: request.merchantId,
                    item: request.item,
                    bundles: request.bundles,
                    bookingDay: _dayString(request.day),
                    pickupTime: request.pickupTime,
                    idempotencyKey:
                        'booking-${DateTime.now().microsecondsSinceEpoch}',
                  );
                  widget.onBookingCreated?.call();
                  return null;
                } catch (error) {
                  return error is Fin08ApiError
                      ? error.message
                      : 'تعذر إرسال الحجز إلى الخادم.';
                }
              },
      ),
    );
    final booking = saved;
    if (!mounted || completed != true || booking == null) return;
    ScaffoldMessenger.of(this.context).showSnackBar(
      SnackBar(content: Text('تم إرسال الحجز ليوم ${_dayString(booking.bookingDay)}.')),
    );
  }

  static String _dayString(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  String get _bookingLabel {
    if (_loading) return 'جارٍ تحميل إعدادات الحجز...';
    if (_error != null) return 'تعذر تحميل إعدادات الحجز';
    final settings = _settings;
    if (settings == null) return 'الحجز غير متاح الآن';
    if (!settings.enabled) return 'باب الحجوزات مغلق حالياً';
    return 'طلب حجز';
  }

  String get _storeStateText {
    final store = _store;
    if (store == null) return 'غير محدد';
    return store.isOpen ? 'مفتوح' : 'مغلق';
  }

  String get _bookingStateText {
    final settings = _settings;
    if (settings == null) return 'غير متاح';
    return settings.enabled ? 'متاح' : 'مغلق';
  }

  List<_StoreMediaView> get _mediaViews {
    final media = _store?.media;
    if (media != null && media.isNotEmpty) {
      return media
          .map((item) => _StoreMediaView(
                id: item.id,
                caption: item.caption,
                isVideo: item.isVideo,
                dataBase64: item.dataBase64,
                mime: item.mime,
              ))
          .toList(growable: false);
    }
    return widget.studioPosts
        .map((post) => _StoreMediaView(
              id: post.id,
              caption: post.caption,
              isVideo: post.isVideo,
              url: post.mediaUrl,
            ))
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final store = _store;
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
      children: [
        _CustomerStoreBanner(
            key: const Key('customer_store_banner'),
            store: store,
            merchantName: widget.merchantName,
            settings: _settings),
        const SizedBox(height: 12),
        AppSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                CircleAvatar(
                    radius: 25,
                    backgroundColor: c.pale,
                    child: Icon(Icons.storefront_outlined, color: c.petrol)),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.merchantName,
                            style: TextStyle(
                                color: c.text,
                                fontWeight: FontWeight.w900,
                                fontSize: 18)),
                        Text('متجر التاجر • علاقة معتمدة',
                            style: TextStyle(
                                color: c.success,
                                fontSize: 10,
                                fontWeight: FontWeight.w800)),
                      ]),
                ),
              ]),
              if (store != null) ...[
                const SizedBox(height: 9),
                if (store.governorate.isNotEmpty || store.market.isNotEmpty)
                  Text('${store.governorate} • ${store.market}',
                      style: TextStyle(color: c.muted, fontSize: 11)),
                if (store.description.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Text(store.description,
                      style:
                          TextStyle(color: c.muted, fontSize: 12, height: 1.5))
                ],
              ],
              if (_storeLoading) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(minHeight: 2),
              ],
              if (_storeError != null) ...[
                const SizedBox(height: 7),
                Text(_storeError!,
                    style: TextStyle(color: c.danger, fontSize: 10)),
              ],
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                    child: _StoreStatusPill(
                        icon: Icons.storefront_outlined,
                        label: 'المحل',
                        value: _storeStateText,
                        active: _store?.isOpen == true)),
                const SizedBox(width: 8),
                Expanded(
                    child: _StoreStatusPill(
                        icon: Icons.event_available_outlined,
                        label: 'الحجز',
                        value: _bookingStateText,
                        active: _settings?.enabled == true)),
              ]),
              const SizedBox(height: 12),
              FilledButton.icon(
                  key: const Key('customer_merchant_store_book'),
                  onPressed:
                      _loading || _settings?.enabled != true ? null : _book,
                  icon: const Icon(Icons.event_available_outlined),
                  label: Text(_bookingLabel)),
              const SizedBox(height: 7),
              OutlinedButton.icon(
                  key: const Key('customer_merchant_store_statement'),
                  onPressed: widget.onOpenStatement,
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('معاينة كشف الحساب')),
              if (_error != null) ...[
                const SizedBox(height: 7),
                Text(_error!, style: TextStyle(color: c.danger, fontSize: 10)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _autoDebtCard(c),
        const SizedBox(height: 13),
        AppSectionTitle(title: 'استوديو ${widget.merchantName}'),
        const SizedBox(height: 5),
        if (_mediaViews.isEmpty)
          _CustomerEmptyCard(
              icon: Icons.perm_media_outlined,
              title: 'لا توجد صور منشورة حالياً',
              body: 'ستظهر صور وفيديوهات استوديو التاجر هنا عند نشرها.')
        else
          _storeMediaGrid(c, _mediaViews),
        const SizedBox(height: 13),
        const AppSectionTitle(title: 'إعلانات التاجر'),
        const SizedBox(height: 5),
        if (store == null || store.ads.isEmpty)
          _CustomerEmptyCard(
              icon: Icons.campaign_outlined,
              title: 'لا توجد إعلانات منشورة',
              body: 'ستظهر عروض وإعلانات التاجر هنا عند نشرها.')
        else
          for (final ad in store.ads) _StoreAdCard(ad: ad),
        const SizedBox(height: 13),
        const AppSectionTitle(title: 'موقع التاجر'),
        const SizedBox(height: 5),
        _locationCard(c, store),
      ],
    );
    return Scaffold(
      appBar: MaqwatiAppBar(title: Text(widget.merchantName)),
      body: RefreshIndicator(
        onRefresh: () async {
          await _loadSettings();
          await _loadStorefront();
          if (widget.relationshipId != null) await _loadPolicy();
        },
        child: list,
      ),
    );
  }

  Widget _autoDebtCard(AppThemeColors c) {
    if (_policyLoading) {
      return AppSurface(
        child: Row(children: [
          const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Text('جارٍ تحميل حالة اعتماد الديون...',
              style: TextStyle(color: c.muted, fontSize: 11)),
        ]),
      );
    }
    final policy = _policy;
    return AppSurface(
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
      child: Material(
        type: MaterialType.transparency,
        child: SwitchListTile(
          key: const Key('customer_store_auto_debt'),
          contentPadding: EdgeInsets.zero,
          secondary: Icon(Icons.verified_user_outlined, color: c.petrol),
          title: Text('اعتماد ديون هذا التاجر تلقائياً',
              style: TextStyle(
                  color: c.text, fontSize: 13, fontWeight: FontWeight.w800)),
          subtitle: Text(
              policy == null
                  ? (_policyError ?? 'حالة الاعتماد التلقائي غير متاحة.')
                  : policy.enabled
                      ? 'مفعّل: تُعتمد ديون هذا التاجر الجديدة تلقائياً.'
                      : 'مغلق: كل دين جديد يحتاج موافقتك اليدوية.',
              style: TextStyle(
                  color: policy == null
                      ? c.danger
                      : policy.enabled
                          ? c.success
                          : c.muted,
                  fontSize: 10)),
          value: policy?.enabled ?? false,
          onChanged:
              policy == null || _policyBusy || widget.ledgerGateway == null
                  ? null
                  : _setAutoDebt,
        ),
      ),
    );
  }

  Widget _storeMediaGrid(AppThemeColors c, List<_StoreMediaView> media) {
    return LayoutBuilder(builder: (context, constraints) {
      final width = (constraints.maxWidth - 9) / 2;
      return Wrap(spacing: 9, runSpacing: 9, children: [
        for (final item in media)
          SizedBox(width: width, child: _StoreMediaCard(item: item)),
      ]);
    });
  }

  Widget _locationCard(AppThemeColors c, CustomerPublicStore? store) {
    final hasPlace = store != null &&
        (store.governorate.trim().isNotEmpty || store.market.trim().isNotEmpty);
    final locationUrl = store?.locationUrl;
    return AppSurface(
      child: Row(children: [
        Container(
            height: 44,
            width: 44,
            decoration: BoxDecoration(
                color: c.pale, borderRadius: BorderRadius.circular(13)),
            child: Icon(Icons.location_on_outlined, color: c.petrol)),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('عنوان المتجر',
                  style: TextStyle(
                      color: c.text,
                      fontSize: 12,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 3),
              Text(
                  hasPlace
                      ? '${store.governorate} • ${store.market}'
                      : 'لم تُنشر بيانات الموقع بعد.',
                  style: TextStyle(color: c.muted, fontSize: 11)),
              if (locationUrl != null && locationUrl.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: TextButton.icon(
                    key: const Key('customer_store_open_map'),
                    onPressed: () => launchUrl(Uri.parse(locationUrl),
                        mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.map_outlined, size: 17),
                    label: const Text('فتح الموقع على الخريطة'),
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

class _CustomerStoreBanner extends StatelessWidget {
  const _CustomerStoreBanner({
    super.key,
    required this.store,
    required this.merchantName,
    required this.settings,
  });
  final CustomerPublicStore? store;
  final String merchantName;
  final BookingIntakeSettings? settings;

  @override
  Widget build(BuildContext context) {
    final value = store;
    final image = value?.displayBanner;
    final data = value?.bannerBase64;
    final hasData = data != null && data.trim().isNotEmpty;
    final hasImage = image != null && image.trim().isNotEmpty;
    final premium = context.premium;
    return Container(
      height: 196,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: premium.forWhiteText(premium.action),
        borderRadius: BorderRadius.circular(23),
        boxShadow: AppColors.cardShadow,
      ),
      child: Stack(fit: StackFit.expand, children: [
        if (hasData)
          Image.memory(base64Decode(data),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink())
        else if (hasImage)
          Image.network(image,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink()),
        if (hasData || hasImage)
          Container(color: Colors.black.withValues(alpha: .38)),
        Positioned(
          left: -38,
          top: -52,
          child: Icon(Icons.storefront_outlined,
              size: 210, color: Colors.white.withValues(alpha: .10)),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .18),
                      border: Border.all(
                          color: Colors.white.withValues(alpha: .27)),
                      borderRadius: BorderRadius.circular(20)),
                  child: const Text('بانر المتجر',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800)),
                ),
                const Spacer(),
                _BannerStatus(
                    open: value?.isOpen,
                    bookingOpen: settings?.enabled == true),
              ]),
              const Spacer(),
              Text(value?.name ?? merchantName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 25)),
              const SizedBox(height: 3),
              Text(
                  value == null
                      ? 'متجر التاجر المعتمد'
                      : '${value.governorate} • ${value.market}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: .93),
                      fontSize: 12)),
              if (value != null && value.description.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(value.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: .88),
                        fontSize: 11)),
              ],
            ],
          ),
        ),
      ]),
    );
  }
}

class _BannerStatus extends StatelessWidget {
  const _BannerStatus({required this.open, required this.bookingOpen});
  final bool? open;
  final bool bookingOpen;
  @override
  Widget build(BuildContext context) {
    final label = open == null
        ? (bookingOpen ? 'حجوزات متاحة' : 'حالة المتجر غير محددة')
        : open!
            ? 'مفتوح'
            : 'مغلق';
    final active = open ?? bookingOpen;
    final c = context.colors;
    final ink = active ? c.success : c.danger;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
          color: c.card,
          border: Border.all(color: ink.withValues(alpha: .25)),
          borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.circle, size: 9, color: ink),
        const SizedBox(width: 5),
        Text(label,
            style: TextStyle(
                color: ink, fontSize: 11, fontWeight: FontWeight.w900)),
      ]),
    );
  }
}

class _StoreStatusPill extends StatelessWidget {
  const _StoreStatusPill(
      {required this.icon,
      required this.label,
      required this.value,
      required this.active});
  final IconData icon;
  final String label;
  final String value;
  final bool active;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
      decoration: BoxDecoration(
          color: active ? c.pale : c.card,
          border: Border.all(color: c.cardBorder),
          borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Icon(icon, size: 18, color: active ? c.petrol : c.muted),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: c.muted, fontSize: 9)),
              Text(value,
                  style: TextStyle(
                      color: active ? c.success : c.muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w900)),
            ],
          ),
        ),
      ]),
    );
  }
}

class _StoreMediaView {
  const _StoreMediaView({
    required this.id,
    required this.caption,
    required this.isVideo,
    this.dataBase64,
    this.mime,
    this.url,
  });
  final String id;
  final String caption;
  final bool isVideo;
  final String? dataBase64;
  final String? mime;
  final String? url;
}

class _StoreMediaCard extends StatelessWidget {
  const _StoreMediaCard({required this.item});
  final _StoreMediaView item;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final data = item.dataBase64;
    final hasData = data != null && data.isNotEmpty;
    final hasUrl = item.url != null && item.url!.trim().isNotEmpty;
    Widget fallback() => Icon(
        item.isVideo ? Icons.play_circle_outline_rounded : Icons.image_outlined,
        size: 34,
        color: c.petrol);
    return AppSurface(
      key: Key('customer_store_media_${item.id}'),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 112,
            decoration: BoxDecoration(
                color: c.pale,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(14))),
            clipBehavior: Clip.antiAlias,
            child: !hasData && !hasUrl
                ? fallback()
                : Stack(fit: StackFit.expand, children: [
                    if (hasData)
                      Image.memory(base64Decode(data),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => fallback())
                    else
                      Image.network(item.url!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => fallback()),
                    if (item.isVideo)
                      Container(
                          color: Colors.black.withValues(alpha: .28),
                          child: const Center(
                              child: Icon(Icons.play_circle_fill,
                                  color: Colors.white, size: 40))),
                  ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(9, 7, 9, 9),
            child: Text(item.caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.text, fontSize: 11)),
          ),
        ],
      ),
    );
  }
}

class _StoreAdCard extends StatelessWidget {
  const _StoreAdCard({required this.ad});
  final StorefrontAd ad;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final data = ad.imageBase64;
    final hasImage = data != null && data.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: AppSurface(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasImage)
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: Image.memory(base64Decode(data),
                    width: 64,
                    height: 64,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                        width: 64,
                        height: 64,
                        color: c.pale,
                        child: Icon(Icons.campaign_outlined, color: c.petrol))),
              )
            else
              Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                      color: c.pale, borderRadius: BorderRadius.circular(12)),
                  child: Icon(Icons.campaign_outlined, color: c.petrol)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(ad.title,
                      style: TextStyle(
                          color: c.text,
                          fontWeight: FontWeight.w900,
                          fontSize: 13)),
                  if (ad.body.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(ad.body,
                        style: TextStyle(
                            color: c.muted, fontSize: 11, height: 1.4)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CustomerMerchantAccountScreen extends StatelessWidget {
  const CustomerMerchantAccountScreen(
      {super.key,
      required this.state,
      required this.customerId,
      required this.merchantId,
      required this.merchantName});
  final AppState state;
  final String customerId;
  final String merchantId;
  final String merchantName;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: MaqwatiAppBar(title: Text(merchantName)),
        body: AnimatedBuilder(
            animation: Listenable.merge(
                [state.movements, state.relationships, state.financialTotals]),
            builder: (context, _) {
              final c = context.colors;
              final matching = state.relationships.value.where((r) =>
                  r.customerId == customerId &&
                  r.merchantId == merchantId &&
                  r.status == RelationshipStatus.approved);
              final relation = matching.isEmpty ? null : matching.first;
              if (relation == null)
                return const _CustomerEmptyCard(
                    icon: Icons.lock_outline,
                    title: 'الحساب غير متاح',
                    body: 'لا يوجد ارتباط معتمد ونشط لهذا الحساب.');
              final rows = state.movements.value
                  .where((m) => m.relationshipId == relation.id)
                  .toList()
                ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
              return ListView(padding: const EdgeInsets.all(14), children: [
                Text('الرصيد المشترك حسب العملة',
                    style: TextStyle(
                        color: c.petrol, fontWeight: FontWeight.w900)),
                const SizedBox(height: 8),
                for (final currency in CurrencyCode.values)
                  _CustomerBalanceCard(
                      state: state,
                      customerId: customerId,
                      merchantId: merchantId,
                      currency: currency),
                const SizedBox(height: 9),
                for (final row in rows)
                  _CustomerMovementCard(
                      movement: row, merchantName: merchantName),
                if (rows.isEmpty)
                  const _CustomerEmptyCard(
                      icon: Icons.receipt_long_outlined,
                      title: 'لا توجد عمليات',
                      body: 'ستظهر العمليات بعد تسجيلها من أحد الطرفين.'),
              ]);
            }),
      );
}

class CustomerPublicStore {
  const CustomerPublicStore(
      {required this.merchantId,
      required this.name,
      required this.governorate,
      required this.market,
      required this.isOpen,
      required this.acceptsBookings,
      this.description = '',
      this.imageUrl,
      this.bannerUrl,
      this.bannerMime,
      this.bannerBase64,
      this.locationUrl,
      this.ads = const [],
      this.media = const [],
      this.bookingSettings});
  final String merchantId;
  final String name;
  final String governorate;
  final String market;
  final bool isOpen;
  final bool acceptsBookings;
  final String description;
  final String? imageUrl;
  final String? bannerUrl;
  final String? bannerMime;
  final String? bannerBase64;
  final String? locationUrl;
  final List<StorefrontAd> ads;
  final List<StorefrontMedia> media;
  final BookingIntakeSettings? bookingSettings;

  String? get displayBanner => bannerUrl ?? imageUrl;

  factory CustomerPublicStore.fromRecord(StorefrontRecord record,
          {String? fallbackName,
          BookingIntakeSettings? bookingSettings,
          bool acceptsBookings = true}) =>
      CustomerPublicStore(
        merchantId: record.merchantId,
        name: record.storeName.isEmpty
            ? (fallbackName ?? record.storeName)
            : record.storeName,
        governorate: record.governorate,
        market: record.market,
        isOpen: record.isOpen,
        acceptsBookings: acceptsBookings,
        bannerMime: record.banner?.mime,
        bannerBase64: record.banner?.base64,
        locationUrl: record.locationUrl,
        ads: record.ads,
        media: record.media,
        bookingSettings: bookingSettings,
      );

  factory CustomerPublicStore.fromSummary(StorefrontSummary summary) =>
      CustomerPublicStore(
        merchantId: summary.merchantId,
        name: summary.storeName,
        governorate: summary.governorate,
        market: summary.market,
        isOpen: summary.isOpen,
        acceptsBookings: summary.acceptsBookings,
      );

  CustomerPublicStore copyWith({
    String? name,
    bool? isOpen,
    bool? acceptsBookings,
    BookingIntakeSettings? bookingSettings,
  }) =>
      CustomerPublicStore(
        merchantId: merchantId,
        name: name ?? this.name,
        governorate: governorate,
        market: market,
        isOpen: isOpen ?? this.isOpen,
        acceptsBookings: acceptsBookings ?? this.acceptsBookings,
        description: description,
        imageUrl: imageUrl,
        bannerUrl: bannerUrl,
        bannerMime: bannerMime,
        bannerBase64: bannerBase64,
        locationUrl: locationUrl,
        ads: ads,
        media: media,
        bookingSettings: bookingSettings ?? this.bookingSettings,
      );
}

class CustomerDiscoverScreen extends StatefulWidget {
  const CustomerDiscoverScreen(
      {super.key,
      required this.stores,
      required this.state,
      required this.customerId,
      required this.onOpenStore,
      this.loading = false,
      this.error,
      this.onRefresh});
  final List<CustomerPublicStore> stores;
  final AppState state;
  final String? customerId;
  final ValueChanged<CustomerPublicStore> onOpenStore;
  final bool loading;
  final String? error;
  final Future<void> Function()? onRefresh;
  @override
  State<CustomerDiscoverScreen> createState() => _CustomerDiscoverScreenState();
}

class _CustomerDiscoverScreenState extends State<CustomerDiscoverScreen> {
  String? _governorate;
  String _market = '';
  bool? _openOnly;
  bool? _bookingOnly;
  String _search = '';
  static const _governorates = [
    'أمانة العاصمة',
    'صنعاء',
    'عدن',
    'تعز',
    'إب',
    'ذمار',
    'الحديدة',
    'حجة',
    'عمران',
    'صعدة',
    'مأرب',
    'حضرموت'
  ];
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final markets = widget.stores
        .where((s) => _governorate == null || s.governorate == _governorate)
        .map((s) => s.market)
        .toSet()
        .toList()
      ..sort();
    final stores = widget.stores
        .where((s) =>
            (_governorate == null || s.governorate == _governorate) &&
            (_market.isEmpty || s.market == _market) &&
            (_openOnly != true || s.isOpen) &&
            (_bookingOnly != true || s.acceptsBookings) &&
            ('${s.name} ${s.market} ${s.governorate}'
                .toLowerCase()
                .contains(_search.toLowerCase())))
        .toList();
    final content = ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
        children: [
          const MaqwatiSectionHeading(title: 'اكتشف', icon: Icons.explore_outlined, subtitle: 'استكشف المتاجر العاملة الآن'),
          const SizedBox(height: 4),
          Text('اختر المحافظة ثم السوق. زيارة المتجر لا تنشئ علاقة مالية.',
              style: TextStyle(color: c.muted, fontSize: 11)),
          const SizedBox(height: 10),
          TextField(
              key: const Key('customer_discover_search'),
              onChanged: (v) => setState(() => _search = v.trim()),
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'ابحث عن متجر أو سوق')),
          const SizedBox(height: 9),
          DropdownButtonFormField<String>(
              key: const Key('customer_discover_governorate'),
              value: _governorate,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'المحافظة',
                  prefixIcon: Icon(Icons.place_outlined)),
              items: [
                const DropdownMenuItem(
                    value: null, child: Text('كل المحافظات')),
                for (final g in _governorates)
                  DropdownMenuItem(value: g, child: Text(g))
              ],
              onChanged: (v) => setState(() {
                    _governorate = v;
                    _market = '';
                  })),
          const SizedBox(height: 7),
          DropdownButtonFormField<String>(
              key: const Key('customer_discover_market'),
              value: _market.isEmpty ? null : _market,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'السوق',
                  prefixIcon: Icon(Icons.store_mall_directory_outlined)),
              items: [
                const DropdownMenuItem(value: null, child: Text('كل الأسواق')),
                for (final m in markets)
                  DropdownMenuItem(value: m, child: Text(m))
              ],
              onChanged: markets.isEmpty
                  ? null
                  : (v) => setState(() => _market = v ?? '')),
          const SizedBox(height: 8),
          Wrap(spacing: 7, runSpacing: 5, children: [
            _FilterChip(
                label: 'كل الحالات',
                selected: _openOnly == null,
                onTap: () => setState(() => _openOnly = null)),
            _FilterChip(
                label: 'مفتوح',
                selected: _openOnly == true,
                onTap: () => setState(() => _openOnly = true)),
            _FilterChip(
                label: 'يستقبل حجوزات',
                selected: _bookingOnly == true,
                onTap: () => setState(
                    () => _bookingOnly = _bookingOnly == true ? null : true)),
          ]),
          const SizedBox(height: 12),
          if (widget.loading && widget.stores.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (widget.loading && widget.stores.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (widget.error != null && widget.stores.isEmpty) ...[
            _CustomerEmptyCard(
                icon: Icons.cloud_off_outlined,
                title: 'تعذر تحميل دليل المتاجر',
                body: widget.error!),
            if (widget.onRefresh != null)
              Center(
                child: TextButton.icon(
                  key: const Key('customer_discover_retry'),
                  onPressed: () => widget.onRefresh!(),
                  icon: const Icon(Icons.refresh),
                  label: const Text('إعادة المحاولة'),
                ),
              ),
          ] else ...[
            if (stores.isEmpty)
              _CustomerEmptyCard(
                  icon: Icons.explore_outlined,
                  title: 'لا توجد متاجر للعرض الآن',
                  body: widget.stores.isEmpty
                      ? 'لا توجد متاجر منشورة في الدليل بعد.'
                      : 'جرّب تغيير المحافظة أو السوق أو الفلاتر.'),
            for (final store in stores)
              _PublicStoreCard(
                  store: store, onTap: () => widget.onOpenStore(store)),
          ],
          const SizedBox(height: 8),
          Text('المتجر المغلق قد يستقبل حجوزات إذا كان هذا الخيار مفعلاً لديه.',
              style: TextStyle(color: c.muted, fontSize: 10)),
        ]);
    final refresh = widget.onRefresh;
    return refresh == null
        ? content
        : RefreshIndicator(onRefresh: refresh, child: content);
  }
}

class _PublicStoreCard extends StatelessWidget {
  const _PublicStoreCard({required this.store, required this.onTap});
  final CustomerPublicStore store;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: AppSurface(
            key: Key('public_store_${store.merchantId}'),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    CircleAvatar(
                        backgroundColor: c.pale,
                        child:
                            Icon(Icons.storefront_outlined, color: c.petrol)),
                    const SizedBox(width: 9),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(store.name,
                              style: TextStyle(
                                  color: c.text, fontWeight: FontWeight.w900)),
                          Text('${store.governorate} • ${store.market}',
                              style: TextStyle(color: c.muted, fontSize: 10))
                        ]))
                  ]),
                  if (store.description.isNotEmpty)
                    Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Text(store.description,
                            style: TextStyle(color: c.muted, fontSize: 11))),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, children: [
                    _StatusTag(
                        text: store.isOpen ? 'مفتوح' : 'مغلق',
                        active: store.isOpen),
                    _StatusTag(
                        text: store.acceptsBookings
                            ? 'يستقبل حجوزات'
                            : 'لا يستقبل حجوزات',
                        active: store.acceptsBookings),
                  ]),
                  const SizedBox(height: 8),
                  OutlinedButton(
                      key: Key('public_store_view_${store.merchantId}'),
                      onPressed: onTap,
                      child: const Text('عرض تفاصيل المتجر')),
                ])));
  }
}

class CustomerPublicStoreDetailsScreen extends StatefulWidget {
  const CustomerPublicStoreDetailsScreen(
      {super.key,
      required this.store,
      required this.state,
      required this.customerId,
      this.bookingGateway,
      this.onBookingCreated});
  final CustomerPublicStore store;
  final AppState state;
  final String? customerId;
  final BookingGateway? bookingGateway;
  final VoidCallback? onBookingCreated;

  @override
  State<CustomerPublicStoreDetailsScreen> createState() =>
      _CustomerPublicStoreDetailsScreenState();
}

class _CustomerPublicStoreDetailsScreenState
    extends State<CustomerPublicStoreDetailsScreen> {
  CustomerPublicStore? _store;
  BookingIntakeSettings? _settings;
  bool _storeLoading = false;
  bool _settingsLoading = false;
  String? _storeError;
  String? _settingsError;

  CustomerPublicStore get _displayStore => _store ?? widget.store;
  BookingIntakeSettings? get _effectiveSettings =>
      _settings ?? _store?.bookingSettings ?? widget.store.bookingSettings;

  @override
  void initState() {
    super.initState();
    _store = widget.store;
    _settings = widget.store.bookingSettings;
    if (widget.bookingGateway != null && widget.customerId != null) {
      _loadStorefront();
      _loadSettings();
    }
  }

  Future<void> _loadStorefront() async {
    final gateway = widget.bookingGateway;
    if (gateway == null) return;
    setState(() {
      _storeLoading = true;
      _storeError = null;
    });
    try {
      final record =
          await gateway.customerPublicStorefront(widget.store.merchantId);
      if (!mounted) return;
      setState(() {
        _store = CustomerPublicStore.fromRecord(
          record,
          fallbackName: widget.store.name,
          bookingSettings: _settings,
          acceptsBookings: _settings?.enabled ?? widget.store.acceptsBookings,
        );
        _storeLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _storeLoading = false;
        _storeError = error is Fin08ApiError
            ? error.message
            : 'تعذر تحميل بيانات واجهة المتجر.';
      });
    }
  }

  Future<void> _loadSettings() async {
    final gateway = widget.bookingGateway;
    if (gateway == null) return;
    setState(() {
      _settingsLoading = true;
      _settingsError = null;
    });
    try {
      final record = await gateway
          .customerMerchantBookingSettings(widget.store.merchantId);
      if (!mounted) return;
      final settings = BookingIntakeSettings(
        enabled: record.enabled,
        allDay: record.allDay,
        opensAtMinute: record.opensAtMinute,
        closesAtMinute: record.closesAtMinute,
      );
      setState(() {
        _settings = settings;
        _store = (_store ?? widget.store).copyWith(
          acceptsBookings: record.enabled,
          bookingSettings: settings,
        );
        _settingsLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      final apiError = error is Fin08ApiError ? error : null;
      setState(() {
        _settingsLoading = false;
        _settingsError = apiError?.code == 'not_found'
            ? 'الحجز متاح للعملاء المرتبطين بالتاجر فقط.'
            : apiError?.message ?? 'تعذر تحميل إعدادات الحجز من الخادم.';
      });
    }
  }

  Future<void> _refresh() async {
    await Future.wait([_loadStorefront(), _loadSettings()]);
  }

  Future<void> _book(BuildContext context) async {
    final id = widget.customerId;
    if (id == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('للحجز، سجّل الدخول بحساب عميل موثق.'),
      ));
      return;
    }
    final settings = _effectiveSettings;
    if (!_displayStore.acceptsBookings || settings == null) return;
    BookingRecord? saved;
    final completed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.colors.card,
      builder: (_) => ClientStoreBookingSheet(
        merchantId: _displayStore.merchantId,
        customerId: id,
        intakeSettings: settings,
        customers: widget.state.customers.value,
        relationships: widget.state.relationships.value,
        onAuthenticatedSubmit: widget.bookingGateway == null
            ? null
            : (request) async {
                try {
                  saved = await widget.bookingGateway!.createCustomerBooking(
                    merchantId: request.merchantId,
                    item: request.item,
                    bundles: request.bundles,
                    bookingDay: _dayString(request.day),
                    pickupTime: request.pickupTime,
                    idempotencyKey:
                        'booking-${DateTime.now().microsecondsSinceEpoch}',
                  );
                  widget.onBookingCreated?.call();
                  return null;
                } catch (error) {
                  return error is Fin08ApiError
                      ? error.message
                      : 'تعذر إرسال الحجز إلى الخادم.';
                }
              },
      ),
    );
    final booking = saved;
    if (!mounted || completed != true || booking == null) return;
    ScaffoldMessenger.of(this.context).showSnackBar(
      SnackBar(content: Text('تم إرسال الحجز ليوم ${_dayString(booking.bookingDay)}.')),
    );
  }

  static String _dayString(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  Future<void> _rate(BuildContext context) async {
    final id = widget.customerId;
    if (id == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('التقييم متاح بعد تسجيل الدخول بحساب موثق.'),
      ));
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.colors.card,
      builder: (_) => CustomerStoreRatingSheet(
        merchantId: _displayStore.merchantId,
        customerId: id,
        customers: widget.state.customers.value,
        relationships: widget.state.relationships.value,
        movements: widget.state.movements.value,
      ),
    );
  }

  List<_StoreMediaView> get _mediaViews => _displayStore.media
      .map((item) => _StoreMediaView(
            id: item.id,
            caption: item.caption,
            isVideo: item.isVideo,
            dataBase64: item.dataBase64,
            mime: item.mime,
          ))
      .toList(growable: false);

  String get _bookingLabel {
    if (_settingsLoading) return 'جارٍ تحميل إعدادات الحجز...';
    if (_settingsError != null) return 'الحجز غير متاح حالياً';
    final settings = _effectiveSettings;
    if (settings == null) return 'الحجز غير متاح الآن';
    if (!settings.enabled) return 'باب الحجوزات مغلق حالياً';
    return 'طلب حجز';
  }

  Widget _locationCard(AppThemeColors c, CustomerPublicStore store) {
    final hasPlace =
        store.governorate.trim().isNotEmpty || store.market.trim().isNotEmpty;
    final locationUrl = store.locationUrl;
    return AppSurface(
      child: Row(children: [
        Container(
            height: 44,
            width: 44,
            decoration: BoxDecoration(
                color: c.pale, borderRadius: BorderRadius.circular(13)),
            child: Icon(Icons.location_on_outlined, color: c.petrol)),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('عنوان المتجر',
                  style: TextStyle(
                      color: c.text,
                      fontSize: 12,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 3),
              Text(
                  hasPlace
                      ? '${store.governorate} • ${store.market}'
                      : 'لم تُنشر بيانات الموقع بعد.',
                  style: TextStyle(color: c.muted, fontSize: 11)),
              if (locationUrl != null && locationUrl.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: TextButton.icon(
                    key: const Key('customer_public_store_open_map'),
                    onPressed: () => launchUrl(Uri.parse(locationUrl),
                        mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.map_outlined, size: 17),
                    label: const Text('فتح الموقع على الخريطة'),
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final store = _displayStore;
    final settings = _effectiveSettings;
    final media = _mediaViews;
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        _CustomerStoreBanner(
            key: const Key('customer_public_store_banner'),
            store: store,
            merchantName: store.name,
            settings: settings),
        if (_storeLoading || _settingsLoading) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(minHeight: 2),
        ],
        if (_storeError != null || _settingsError != null) ...[
          const SizedBox(height: 7),
          Text(_storeError ?? _settingsError!,
              style: TextStyle(color: c.danger, fontSize: 10)),
        ],
        const SizedBox(height: 13),
        Text(store.name,
            style: TextStyle(
                color: c.text, fontWeight: FontWeight.w900, fontSize: 19)),
        const SizedBox(height: 4),
        Text('${store.governorate} • ${store.market}',
            style: TextStyle(color: c.muted, fontSize: 11)),
        if (store.description.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(store.description,
              style: TextStyle(color: c.muted, fontSize: 12, height: 1.5))
        ],
        const SizedBox(height: 12),
        Wrap(spacing: 7, children: [
          _StatusTag(
              text: store.isOpen ? 'مفتوح' : 'مغلق', active: store.isOpen),
          _StatusTag(
              text:
                  store.acceptsBookings ? 'يستقبل حجوزات' : 'لا يستقبل حجوزات',
              active: store.acceptsBookings),
        ]),
        const SizedBox(height: 16),
        FilledButton.icon(
            key: const Key('customer_store_book'),
            onPressed: settings == null || !settings.enabled
                ? null
                : () => _book(context),
            icon: const Icon(Icons.event_available_outlined),
            label: Text(_bookingLabel)),
        if (widget.state.financialGateway != null)
          OutlinedButton.icon(
              key: const Key('public_store_financial_link'),
              onPressed: () async {
                final accepted = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                            title: const Text('طلب ارتباط مالي'),
                            content: const Text(
                                'يظهر طلبك للتاجر ولديه في قائمة العملاء بحالة معلقة. لا يُعتمد الارتباط ولا أي دين بسبب تصفح المتجر أو إرسال الطلب وحده.'),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('إلغاء')),
                              FilledButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('إرسال الطلب'))
                            ]));
                if (accepted != true) return;
                try {
                  final row = await widget.state.financialGateway!
                      .sendCycleAction('relationships/request',
                          {'merchant_id': widget.store.merchantId});
                  if (context.mounted)
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(row['status'] == 'approved'
                            ? 'الارتباط معتمد بالفعل.'
                            : row['status'] == 'rejected'
                                ? 'طلب الارتباط السابق مرفوض.'
                                : 'الطلب محفوظ، وتبقى الموافقة للطرف الآخر الذي لم يبدأ الطلب.')));
                } catch (e) {
                  if (context.mounted)
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(e.toString())));
                }
              },
              icon: const Icon(Icons.handshake_outlined),
              label: const Text('طلب ارتباط مالي')),
        OutlinedButton.icon(
            key: const Key('customer_store_rate'),
            onPressed: () => _rate(context),
            icon: const Icon(Icons.star_outline_rounded),
            label: const Text('تقييم المتجر')),
        const SizedBox(height: 14),
        if (media.isNotEmpty) ...[
          const AppSectionTitle(title: 'صور وفيديوهات المتجر'),
          const SizedBox(height: 5),
          LayoutBuilder(builder: (context, constraints) {
            final width = (constraints.maxWidth - 9) / 2;
            return Wrap(spacing: 9, runSpacing: 9, children: [
              for (final item in media)
                SizedBox(width: width, child: _StoreMediaCard(item: item)),
            ]);
          }),
          const SizedBox(height: 13),
        ],
        if (store.ads.isNotEmpty) ...[
          const AppSectionTitle(title: 'إعلانات المتجر'),
          const SizedBox(height: 5),
          for (final ad in store.ads) _StoreAdCard(ad: ad),
          const SizedBox(height: 13),
        ],
        const AppSectionTitle(title: 'موقع المتجر'),
        const SizedBox(height: 5),
        _locationCard(c, store),
        const SizedBox(height: 10),
        Text(
            'حالة فتح المتجر واستقباله للحجوزات إعدادان مستقلان. زيارة المتجر أو الحجز لا تنشئ ديناً أو علاقة مالية.',
            textAlign: TextAlign.center,
            style: TextStyle(color: c.muted, fontSize: 10, height: 1.4)),
      ],
    );
    return Scaffold(
      appBar: MaqwatiAppBar(title: Text(store.name)),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: list,
      ),
    );
  }
}

/// Product information supplied with an explicitly classified Studio post.
class CustomerStudioProduct {
  const CustomerStudioProduct({
    required this.minPrice,
    required this.maxPrice,
    required this.currency,
    required this.weightGrams,
    this.additionalImages = const [],
  });

  final Decimal minPrice;
  final Decimal maxPrice;
  final CurrencyCode currency;
  final int weightGrams;
  final List<ImageProvider> additionalImages;

  bool get isValid =>
      minPrice > Decimal.zero && maxPrice >= minPrice && weightGrams > 0;
}

class CustomerStudioPost {
  const CustomerStudioPost(
      {required this.id,
      required this.merchantId,
      required this.merchantName,
      required this.caption,
      required this.createdAt,
      this.mediaUrl,
      this.isVideo = false,
      this.isFavorite = false,
      this.isLiked = false,
      this.product});
  final String id;
  final String merchantId;
  final String merchantName;
  final String caption;
  final DateTime createdAt;
  final String? mediaUrl;
  final bool isVideo;
  final bool isFavorite;
  final bool isLiked;
  final CustomerStudioProduct? product;
}

class CustomerBooking {
  const CustomerBooking(
      {required this.id,
      required this.merchantName,
      required this.description,
      required this.createdAt,
      required this.status,
      this.pickupDay,
      this.offerQuantity,
      this.offerUnitPrice,
      this.currency = CurrencyCode.yer,
      this.debtStatus});
  final DateTime? pickupDay;
  final int? offerQuantity;
  final Decimal? offerUnitPrice;
  final CurrencyCode currency;
  final String? debtStatus;
  final String id;
  final String merchantName;
  final String description;
  final DateTime createdAt;
  final String status;
}

class CustomerStudioScreen extends StatefulWidget {
  const CustomerStudioScreen(
      {super.key,
      required this.posts,
      required this.bookings,
      required this.verifiedSession,
      this.bookingsLoading = false,
      this.bookingsError,
      this.onRefreshBookings,
      this.onConfirmBooking,
      this.onOpenMerchant});
  final List<CustomerStudioPost> posts;
  final List<CustomerBooking> bookings;
  final bool verifiedSession;
  final bool bookingsLoading;
  final String? bookingsError;
  final Future<void> Function()? onRefreshBookings;
  final Future<void> Function(String, int)? onConfirmBooking;
  final ValueChanged<CustomerStudioPost>? onOpenMerchant;
  @override
  State<CustomerStudioScreen> createState() => _CustomerStudioScreenState();
}

class _CustomerStudioScreenState extends State<CustomerStudioScreen> {
  int _tab = 0;
  String? _confirming;

  Future<void> _confirm(CustomerBooking booking) async {
    final submit = widget.onConfirmBooking;
    final initial = booking.offerQuantity;
    if (submit == null || initial == null || _confirming != null) return;
    setState(() => _confirming = booking.id);
    try {
      final form = GlobalKey<FormState>();
      var quantity = initial;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('الموافقة على الحجز'),
          content: SingleChildScrollView(child: Form(key: form, child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (booking.offerUnitPrice != null)
                Text('سعر الوحدة: ${FinanceDisplay.amount(booking.offerUnitPrice!)} '
                    '${FinanceDisplay.currencyCode(booking.currency)}'),
              const Text('حدد الكمية لاعتماد الحجز. هذا لا يُنشئ مديونية.'),
              TextFormField(
                key: const Key('customer_booking_confirm_quantity'),
                initialValue: initial.toString(),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'الكمية'),
                validator: (value) {
                  var input = value?.trim() ?? '';
                  const digits = '٠١٢٣٤٥٦٧٨٩';
                  for (var i = 0; i < digits.length; i++) {
                    input = input.replaceAll(digits[i], '$i');
                  }
                  final parsed = int.tryParse(input, radix: 10);
                  if (parsed == null || parsed < 1 || parsed > 10000) {
                    return 'أدخل كمية من 1 إلى 10000';
                  }
                  quantity = parsed;
                  return null;
                },
              ),
            ],
          ))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('رجوع')),
            FilledButton(onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(dialog, true);
            }, child: const Text('اعتماد الحجز')),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
      await submit(booking.id, quantity);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم اعتماد الحجز وإبلاغ التاجر داخل التطبيق.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error is Fin08ApiError ? error.message : 'تعذر اعتماد الحجز. حدّث القائمة ثم حاول مجدداً.')));
    } finally {
      if (mounted) setState(() => _confirming = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final leading = <Widget>[
      const MaqwatiSectionHeading(title: 'استديو', icon: Icons.video_collection_outlined, subtitle: 'استوديو التجار'),
      const SizedBox(height: 4),
      Text('صور وفيديوهات المتاجر العامة والتجار المرتبطين بك.',
          style: TextStyle(color: c.muted, fontSize: 11)),
      const SizedBox(height: 10),
      SegmentedButton<int>(
          key: const Key('customer_studio_tabs'),
          segments: const [
            ButtonSegment(
                value: 0,
                label: Text('المحتوى'),
                icon: Icon(Icons.photo_library_outlined)),
            ButtonSegment(
                value: 1,
                label: Text('حجوزاتي'),
                icon: Icon(Icons.event_note_outlined))
          ],
          selected: {_tab},
          onSelectionChanged: (values) {
            setState(() => _tab = values.first);
            if (_tab == 1) widget.onRefreshBookings?.call();
          }),
      const SizedBox(height: 11),
      if (_tab == 0) ...[
        if (widget.posts.isEmpty)
          _CustomerEmptyCard(
              icon: Icons.perm_media_outlined,
              title: 'لا يوجد محتوى متاح حالياً',
              body:
                  'سيظهر محتوى التجار بعد ربط الاستوديو بدليل المتاجر والصلاحيات.'),
      ] else ...[
        if (widget.bookingsLoading)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        if (widget.bookingsError != null)
          _CustomerEmptyCard(
              icon: Icons.cloud_off_outlined,
              title: 'تعذر تحميل الحجوزات',
              body: widget.bookingsError!),
        if (!widget.verifiedSession)
          _CustomerEmptyCard(
              icon: Icons.lock_outline,
              title: 'حجوزاتك خاصة',
              body: 'تسجيل الدخول الموثق مطلوب لعرض حجوزاتك.'),
        if (widget.verifiedSession &&
            !widget.bookingsLoading &&
            widget.bookingsError == null &&
            widget.bookings.isEmpty)
          _CustomerEmptyCard(
              icon: Icons.event_busy_outlined,
              title: 'لا توجد حجوزات',
              body:
                  'حجوزاتك لدى المتاجر ستظهر هنا بعد إرسالها أو تأكيدها.'),
        if (widget.verifiedSession)
          for (final booking in widget.bookings)
            _BookingCard(
              booking: booking,
              onConfirm: booking.offerQuantity != null && widget.onConfirmBooking != null &&
                  _confirming == null ? () => _confirm(booking) : null,
            ),
      ],
    ];
    final postCount = _tab == 0 ? widget.posts.length : 0;
    final list = ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
      // Media previews should not start outside the Studio viewport.
      cacheExtent: _tab == 0 ? 0 : null,
      itemCount: leading.length + postCount,
      itemBuilder: (context, index) {
        if (index < leading.length) return leading[index];
        final post = widget.posts[index - leading.length];
        return _StudioPostCard(
          post: post,
          onOpenMerchant: widget.onOpenMerchant == null
              ? null
              : () => widget.onOpenMerchant!(post),
        );
      },
    );
    final refresh = widget.onRefreshBookings;
    if (refresh == null) return list;
    return RefreshIndicator(onRefresh: refresh, child: list);
  }
}

class _StudioPostCard extends StatelessWidget {
  const _StudioPostCard({required this.post, required this.onOpenMerchant});
  final CustomerStudioPost post;
  final VoidCallback? onOpenMerchant;

  void _showProduct(BuildContext context, CustomerStudioProduct product) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .5,
      ),
      builder: (sheet) => _StudioProductSheet(
        product: product,
        onOpenMerchant: onOpenMerchant == null ? null : () {
          Navigator.of(sheet).pop();
          onOpenMerchant!();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final product = post.product;
    final validProduct = product != null && product.isValid ? product : null;
    final fallback = Icon(
      post.isVideo ? Icons.play_circle_outline_rounded : Icons.image_outlined,
      size: 42,
      color: c.petrol,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppSurface(
        key: Key('customer_studio_post_${post.id}'),
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(14)),
              child: ColoredBox(
                color: c.pale,
                child: SizedBox(
                  height: 150,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      KeyedSubtree(
                        key: Key('customer_studio_media_${post.id}'),
                        child: post.mediaUrl == null
                            ? fallback
                            : Image.network(
                                post.mediaUrl!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => fallback,
                              ),
                      ),
                      if (post.mediaUrl != null && post.isVideo)
                        const Center(
                          child: Icon(Icons.play_circle_fill_rounded,
                              size: 46, color: Colors.white),
                        ),
                      if (validProduct != null)
                        Positioned(
                          right: 5,
                          bottom: 3,
                          child: Material(
                            color: c.pale,
                            borderRadius: BorderRadius.circular(20),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'إعجاب',
                                  onPressed: null,
                                  icon: Icon(post.isLiked
                                      ? Icons.favorite
                                      : Icons.favorite_border),
                                ),
                                const IconButton(
                                  tooltip: 'مشاركة',
                                  onPressed: null,
                                  icon: Icon(Icons.share_outlined),
                                ),
                                IconButton(
                                  key: Key('customer_studio_cart_${post.id}'),
                                  tooltip: 'تفاصيل المنتج',
                                  color: c.petrol,
                                  onPressed: () => _showProduct(context, validProduct),
                                  icon: const Icon(Icons.shopping_cart_outlined),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextButton(
                    key: Key('customer_studio_merchant_${post.id}'),
                    onPressed: onOpenMerchant,
                    child: Text(post.merchantName),
                  ),
                  Text(post.caption,
                      style: TextStyle(color: c.text, fontSize: 11)),
                  const SizedBox(height: 8),
                  Row(children: [
                    if (validProduct == null)
                      IconButton(
                        tooltip: 'إعجاب',
                        onPressed: null,
                        icon: Icon(post.isLiked
                            ? Icons.favorite
                            : Icons.favorite_border),
                      ),
                    IconButton(
                      tooltip: 'مفضلة',
                      onPressed: null,
                      icon: Icon(post.isFavorite
                          ? Icons.bookmark
                          : Icons.bookmark_border),
                    ),
                    if (validProduct == null)
                      const IconButton(
                        tooltip: 'مشاركة',
                        onPressed: null,
                        icon: Icon(Icons.share_outlined),
                      ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'التفاعل يتطلب ربط الحساب بالخادم',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.muted, fontSize: 9),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StudioProductSheet extends StatelessWidget {
  const _StudioProductSheet({required this.product, this.onOpenMerchant});
  final CustomerStudioProduct product;
  final VoidCallback? onOpenMerchant;

  @override
  Widget build(BuildContext context) {
    final min = FinanceDisplay.amount(product.minPrice);
    final max = FinanceDisplay.amount(product.maxPrice);
    final currency = FinanceDisplay.currencyCode(product.currency);
    final price = product.minPrice == product.maxPrice ? min : 'من $min إلى $max';
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const Key('customer_studio_product_sheet'),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('تفاصيل المنتج', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text('السعر: $price $currency',
                key: const Key('customer_studio_product_price')),
            Text('الوزن: ${product.weightGrams} جم',
                key: const Key('customer_studio_product_weight')),
            if (product.additionalImages.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 80,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: product.additionalImages.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) => ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image(
                      key: Key('customer_studio_gallery_$index'),
                      image: product.additionalImages[index],
                      width: 80,
                      height: 80,
                      fit: BoxFit.cover,
                      semanticLabel: 'صورة إضافية للمنتج',
                      errorBuilder: (_, __, ___) => const SizedBox(
                        width: 80,
                        child: Icon(Icons.broken_image_outlined),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton(
                  key: const Key('customer_studio_product_merchant'),
                  onPressed: onOpenMerchant,
                  child: const Text('صفحة التاجر'),
                ),
                // The legacy booking endpoint can confirm without settled
                // payment. Never route Studio purchases through that endpoint.
                const FilledButton(
                  key: Key('customer_studio_book_pay'),
                  onPressed: null,
                  child: Text('حجز ودفع'),
                ),
              ],
            ),
            const Text('الحجز والدفع من الاستوديو غير متاحين حاليًا.'),
          ],
        ),
      ),
    );
  }
}

class _BookingCard extends StatelessWidget {
  const _BookingCard({required this.booking, this.onConfirm});
  final VoidCallback? onConfirm;
  final CustomerBooking booking;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: AppSurface(
            key: Key('customer_booking_${booking.id}'),
            child: Row(children: [
              Icon(Icons.event_available_outlined, color: c.petrol),
              const SizedBox(width: 9),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(booking.merchantName,
                        style: TextStyle(
                            color: c.text, fontWeight: FontWeight.w900)),
                    Text(booking.description,
                        style: TextStyle(color: c.muted, fontSize: 10)),
                    Text('${booking.pickupDay == null ? '' : 'الاستلام: '}'
                        '${_dateLabel(booking.pickupDay ?? booking.createdAt)} • ${booking.status}',
                        style: TextStyle(
                            color: c.pendingText,
                            fontSize: 10,
                            fontWeight: FontWeight.w700)),
                    if (booking.debtStatus != null)
                      Text(switch (booking.debtStatus) {
                        'approved' => 'تم اعتماد المديونية',
                        'rejected' => 'تم رفض طلب المديونية',
                        _ => 'طلب المديونية بانتظار قرارك في الحسابات',
                      }),
                    if (onConfirm != null)
                      OutlinedButton(onPressed: onConfirm, child: const Text('موافقة وتحديد الكمية')),
                  ])),
            ])));
  }
}

class _CustomerAccountsAssistant extends StatelessWidget {
  const _CustomerAccountsAssistant(
      {required this.state, required this.customerId});
  final AppState state;
  final String customerId;
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(title: const Text('مساعد حساباتي')),
      body: AnimatedBuilder(
          animation: Listenable.merge(
              [state.movements, state.relationships, state.financialTotals]),
          builder: (context, _) {
            final c = context.colors;
            final customerMovements = state.movements.value
                .where((m) =>
                    m.customerId == customerId &&
                    state.relationships.value.any((r) =>
                        r.id == m.relationshipId &&
                        r.status == RelationshipStatus.approved))
                .toList();
            return ListView(padding: const EdgeInsets.all(16), children: [
              _CustomerHero(
                  name: 'ملخص حساباتك',
                  subtitle: 'تحليل حسابي مبسط حسب العملة. لا يجمع العملات.'),
              const SizedBox(height: 14),
              for (final currency in CurrencyCode.values) ...[
                _CustomerBalanceCard(
                    state: state, customerId: customerId, currency: currency),
                Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: AppSurface(
                        child: Text(
                            'معتمدة: ${FinanceDisplay.amount(MovementCalculator.approvedDebts(customerMovements, customerId: customerId, currency: currency))} ديون • ${FinanceDisplay.amount(MovementCalculator.approvedPayments(customerMovements, customerId: customerId, currency: currency))} دفعات',
                            style: TextStyle(color: c.muted, fontSize: 10)))),
              ],
              const SizedBox(height: 6),
              Text(
                  'هذا الملخص حسابي من الحركات المتاحة، وليس نصيحة ائتمانية أو قراراً آلياً.',
                  style: TextStyle(color: c.muted, fontSize: 10)),
            ]);
          }));
}

class _CustomerEmptyCard extends StatelessWidget {
  const _CustomerEmptyCard(
      {required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AppSurface(
        padding: const EdgeInsets.all(21),
        child: Column(children: [
          Icon(icon, color: c.muted, size: 31),
          const SizedBox(height: 8),
          Text(title,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: c.text, fontWeight: FontWeight.w900, fontSize: 13)),
          const SizedBox(height: 5),
          Text(body,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.muted, fontSize: 11, height: 1.4))
        ]));
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip(
      {required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
        padding: const EdgeInsetsDirectional.only(end: 5),
        child: ChoiceChip(
            label: Text(label),
            selected: selected,
            onSelected: (_) => onTap(),
            selectedColor: c.pale,
            labelStyle: TextStyle(
                fontFamily: 'Cairo',
                color: selected ? c.link : c.muted,
                fontSize: 10,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w500),
            side: BorderSide(color: selected ? c.mint : c.cardBorder)));
  }
}

class _AmountSummaryRow extends StatelessWidget {
  const _AmountSummaryRow(
      {required this.label,
      required this.value,
      required this.currency,
      this.highlight = false});
  final String label;
  final Decimal value;
  final CurrencyCode? currency;
  final bool highlight;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final amount = currency == null
        ? '${FinanceDisplay.amount(value)} — افصل العملة'
        : '${FinanceDisplay.amount(value)} ${FinanceDisplay.currencySymbol(currency!)}';
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(
              child: Text(label,
                  style: TextStyle(
                      color: highlight ? c.pendingText : c.muted,
                      fontSize: 10))),
          Text(amount,
              style: TextStyle(
                  color: highlight ? c.pendingText : c.text,
                  fontWeight: FontWeight.w900,
                  fontSize: 10))
        ]));
  }
}

class _StatusTag extends StatelessWidget {
  const _StatusTag({required this.text, required this.active});
  final String text;
  final bool active;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
            color: active ? c.pale : c.pendingBackground,
            borderRadius: BorderRadius.circular(8)),
        child: Text(text,
            style: TextStyle(
                color: active ? c.petrol : c.pendingText,
                fontSize: 9,
                fontWeight: FontWeight.w800)));
  }
}

String _dateLabel(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
