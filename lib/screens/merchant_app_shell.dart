import '../widgets/workspace_scaffold.dart';
import '../services/fin14_batch_gateway.dart';
import '../services/fin16_credit_gateway.dart';
import 'fin13_relationship_ledger_screen.dart';
import '../widgets/financial_offline_banner.dart';
import '../services/financial_sync.dart';
import 'engagement_screens.dart';
import 'staff_screens.dart';
import '../widgets/notifications/subscription_notifications_host.dart';
import 'subscriptions_screen.dart';
import 'package:flutter/material.dart';

import '../models/app_models.dart';
import '../models/merchant_pending_models.dart';
import '../services/app_state.dart';
import '../services/fin08_api_client.dart';
import '../services/fin08_merchant_projection.dart';
import '../services/fin13_ledger_gateway.dart';
import '../services/fin15_amendment_gateway.dart';
import '../theme/app_colors.dart';
import '../widgets/account_settings_sheet.dart';
import '../widgets/app_chrome.dart';
import '../widgets/customers/customer_invitation_sheet.dart';
import '../widgets/customers/merchant_add_contact_dialog.dart';
import '../widgets/customers/merchant_claim_dialog.dart';
import '../widgets/customers/merchant_quick_contact_picker.dart';
import '../widgets/notifications/maqwati_incoming_notification_host.dart';
import '../widgets/notifications/maqwati_notifications_sheet.dart';
import '../widgets/quick_actions/quick_actions_sheet.dart';
import '../widgets/quick_actions/customer_qr_scanner.dart';
import '../services/customer_contact_code.dart';
import 'customer_details_screen.dart';
import 'fin15_amendments_screen.dart';
import 'fin08_merchant_book_screen.dart';
import 'home_screen.dart';
import 'merchant_tabs.dart';

/// Merchant-only UI shell, reachable only after trusted server authentication.
/// The only owner of top and bottom navigation across merchant pages.
class MerchantAppShell extends StatefulWidget {
  const MerchantAppShell({
    super.key,
    required this.isDark,
    required this.onToggleTheme,
    this.merchantId,
    this.verifiedCustomerMatches = const [],
    this.verifiedClaimDecisions = const [],
    this.verifiedTransferredClaimIds = const <String>{},
    this.incomingNotification,
    this.onOpenFin08,
    this.onLogout,
    this.readOnly = false,
    this.gateway,
    this.ledgerGateway,
    this.amendmentGateway,
    this.batchGateway,
    this.creditGateway,
    this.accountName = 'حساب التاجر',
  });

  final bool isDark;
  final VoidCallback onToggleTheme;

  /// Verified merchant ID from the authenticated server session.
  final String? merchantId;
  final List<VerifiedCustomerContactMatch> verifiedCustomerMatches;
  final List<VerifiedCustomerClaimDecision> verifiedClaimDecisions;
  final Set<String> verifiedTransferredClaimIds;

  /// An authenticated notification-stream event; null unless connected.
  final MaqwatiNotificationEvent? incomingNotification;
  final VoidCallback? onOpenFin08;
  final VoidCallback? onLogout;

  /// Authenticated sessions must not write local-only financial records.
  final bool readOnly;

  /// When present, the shell replaces all empty demo state with a read-only
  /// FIN-08/FIN-13 server projection.
  final Fin08ClaimsGateway? gateway;
  final Fin13LedgerGateway? ledgerGateway;
  final Fin15AmendmentGateway? amendmentGateway;
  final Fin14BatchGateway? batchGateway;
  final Fin16CreditGateway? creditGateway;
  final String accountName;

  @override
  State<MerchantAppShell> createState() => _MerchantAppShellState();
}

class _MerchantAppShellState extends State<MerchantAppShell> {
  final AppState _state = AppState();
  final _navigator = GlobalKey<NavigatorState>();
  ModalBottomSheetRoute<QuickActionKind>? _quickAddRoute;
  FinancialSyncController? _cycle;
  int _selectedIndex = 0;
  bool _spaceHasInlineBack = false;
  CustomerModel? _selectedCustomer;
  CurrencyCode _customerDetailCurrency = CurrencyCode.yer;
  Fin08MerchantProjection? _projection;
  List<Fin15Amendment> _pendingAmendments = const [];
  bool _amendmentsLoadFailed = false;
  Object? _loadError;
  bool _loading = false;
  bool _hasLoaded = false;

  @override
  void initState() {
    super.initState();
    if (widget.gateway is Fin08HttpClaimsGateway && widget.merchantId != null) {
      _cycle = FinancialSyncController(
          gateway: widget.gateway as Fin08HttpClaimsGateway,
          state: _state,
          subject: widget.merchantId!,
          merchant: true);
      _cycle!.addListener(_applyCycle);
    }
    if (widget.gateway != null) {
      _loadProjection();
    }
  }

  @override
  void dispose() {
    _cycle?.removeListener(_applyCycle);
    _cycle?.dispose();
    _state.dispose();
    super.dispose();
  }

  void _applyCycle() {
    final cycle = _cycle;
    if (!mounted || cycle == null) return;
    final matches = cycle.contacts.values
        .where((c) => c['customer_id'] != null)
        .map((c) => VerifiedCustomerContactMatch(
            merchantId: widget.merchantId!,
            contactId: c['contact_id'] as String,
            customerId: c['contact_id'] as String,
            verifiedAt: cycle.loadedAt ?? DateTime.now()))
        .toList();
    setState(() {
      _hasLoaded = true;
      _loadError = cycle.error;
      _projection = Fin08MerchantProjection(
          customers: _state.customers.value,
          relationships: _state.relationships.value,
          movements: _state.movements.value,
          contacts: _state.merchantContacts.value,
          pendingDebts: _state.merchantPendingDebts.value,
          pendingPayments: _state.merchantPendingPayments.value,
          verifiedCustomerMatches: matches,
          verifiedTransferredClaimIds: const {},
          loadedAt: cycle.loadedAt ?? DateTime.now(),
          contactCount: cycle.contacts.length,
          claimCount:
              cycle.records.values.where((r) => r['source'] == 'claim').length,
          ledgerOperationCount: cycle.records.values
              .where((r) => r['status'] == 'approved')
              .length);
    });
  }

  Future<void> _loadProjection() async {
    final gateway = widget.gateway;
    if (gateway == null || _loading) return;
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
      final relationshipsGateway = gateway is Fin08MerchantRelationshipsGateway
          ? gateway as Fin08MerchantRelationshipsGateway
          : null;
      final projection = await Fin08MerchantProjectionLoader(
        merchantId: widget.merchantId ?? '',
        claimsGateway: gateway,
        relationshipsGateway: relationshipsGateway,
        ledgerGateway: widget.ledgerGateway,
      ).load();
      var pendingAmendments = const <Fin15Amendment>[];
      var amendmentsLoadFailed = false;
      final amendmentGateway = widget.amendmentGateway;
      if (amendmentGateway != null) {
        try {
          pendingAmendments = await _loadPendingAmendments(amendmentGateway);
        } catch (_) {
          amendmentsLoadFailed = true;
        }
      }
      if (!mounted) return;
      _state.customers.value = projection.customers;
      _state.relationships.value = projection.relationships;
      _state.movements.value = projection.movements;
      _state.merchantContacts.value = projection.contacts;
      _state.merchantPendingDebts.value = projection.pendingDebts;
      _state.merchantPendingPayments.value = projection.pendingPayments;
      setState(() {
        _projection = projection;
        _pendingAmendments = pendingAmendments;
        _amendmentsLoadFailed = amendmentsLoadFailed;
        _hasLoaded = true;
      });
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<List<Fin15Amendment>> _loadPendingAmendments(
      Fin15AmendmentGateway gateway) async {
    final pending = <Fin15Amendment>[];
    final seenCursors = <String>{};
    String? cursor;
    for (var page = 0; page < 5; page++) {
      final result = await gateway.list(forMerchant: true, cursor: cursor);
      pending.addAll(result.items.where((item) => item.pending));
      final next = result.nextCursor;
      if (next == null || !seenCursors.add(next)) break;
      cursor = next;
    }
    pending.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return List.unmodifiable(pending);
  }

  Future<void> _openAmendments() async {
    final gateway = widget.amendmentGateway;
    if (gateway == null) return;
    await _navigator.currentState!.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Fin15AmendmentsScreen(
          gateway: gateway,
          forMerchant: true,
        ),
      ),
    );
    if (mounted) _loadProjection();
  }

  String _errorText(Object error) => error is Fin08ApiError
      ? error.message
      : 'تعذر قراءة بيانات FIN08 من الخادم. لم تُعرض أي بيانات تجريبية.';

  String get _lastLoadedLabel {
    final projection = _projection;
    if (projection == null) return '';
    final local = projection.loadedAt.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return 'آخر تحديث $hour:$minute • ${projection.contactCount} جهة اتصال • '
        '${projection.claimCount} مطالبة • '
        '${projection.ledgerOperationCount} قيد معتمد';
  }

  Future<void> _showQuickAddSheet() async {
    final navigator = _navigator.currentState;
    if (navigator == null) return;
    final opened = _quickAddRoute;
    if (opened != null) {
      if (opened.isCurrent) navigator.pop();
      return;
    }
    // The workspace navigator ends above the persistent bottom bar. Opening
    // a route here leaves the bottom navigation visible and usable.
    final labels = MaterialLocalizations.of(context);
    final route = ModalBottomSheetRoute<QuickActionKind>(
      barrierLabel: labels.scrimLabel,
      barrierOnTapHint: labels.scrimOnTapHint(labels.bottomSheetLabel),
      backgroundColor: Colors.transparent,
      elevation: 0,
      showDragHandle: false,
      isScrollControlled: true,
      modalBarrierColor: const Color(0x5514244D),
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (_) => const Padding(
        padding: EdgeInsets.fromLTRB(10, 0, 10, 8),
        child: QuickActionsSheet(),
      ),
    );
    _quickAddRoute = route;
    var action = await navigator.push(route);
    if (identical(_quickAddRoute, route)) _quickAddRoute = null;
    if (!mounted || action == null) return;
    String? scannedPhone;
    if (action == QuickActionKind.scanCustomerCode) {
      if (customerQrScannerSupported) {
        final result = await showCustomerQrScanner(context,
            accepts: (payload) => CustomerContactCode.read(payload) != null);
        if (!mounted || result == null) return;
        if (result.isNotEmpty) {
          scannedPhone = CustomerContactCode.read(result);
          if (scannedPhone == null) return;
        }
      } else {
        final useManual = await showCustomerCodeManualFallback(context);
        if (!mounted || useManual != true) return;
      }
      action = QuickActionKind.addCustomer;
    }
    final gateway = widget.gateway;
    if (gateway != null) {
      if (action == QuickActionKind.addCustomer) {
        await _addMerchantContact(initialPhone: scannedPhone);
      } else {
        await _newQuickClaim(action == QuickActionKind.addDebt
            ? MovementType.debt
            : MovementType.payment);
      }
      return;
    }
    if (widget.readOnly) {
      widget.onOpenFin08?.call();
      return;
    }
    if (action == QuickActionKind.addCustomer) {
      await showCustomerInvitationSheet(
        context,
        state: _state,
        merchantId: widget.merchantId,
        initialPhone: scannedPhone,
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.colors.card,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => MovementEntrySheet(
        state: _state,
        merchantId: widget.merchantId,
        type: action == QuickActionKind.addDebt
            ? MovementType.debt
            : MovementType.payment,
      ),
    );
  }

  Future<void> _addMerchantContact({String? initialPhone}) async {
    final gateway = widget.gateway;
    if (gateway == null) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MerchantAddContactDialog(
        gateway: gateway,
        initialPhone: initialPhone,
      ),
    );
    if (mounted && saved == true) await _loadProjection();
  }

  Future<void> _newQuickClaim(MovementType type) async {
    final gateway = widget.gateway;
    if (gateway == null) return;
    final contact = await showDialog<Fin08MerchantContact>(
      context: context,
      builder: (_) => MerchantQuickContactPicker(gateway: gateway, type: type),
    );
    if (!mounted || contact == null || widget.gateway != gateway) return;
    final receipt = await showMerchantClaimDialog(
      context, gateway: gateway, contact: contact, type: type,
    );
    if (!mounted || receipt == null || widget.gateway != gateway) return;
    final warning = receipt.creditWarning;
    final status = receipt.localQueued
        ? 'حُفظت العملية على الجهاز، بانتظار المزامنة. لم تُعتمد بعد.'
        : warning != null
            ? 'أُرسل الدين؛ تنبيه ائتماني: المبلغ المتوقع ${warning.projected} ${warning.currency.name.toUpperCase()} يتجاوز الحد ${warning.limit}.'
            : receipt.ledgerPosted
                ? 'أكد الخادم اعتماد العملية في الرصيد.'
                : 'حُفظت العملية خارج الرصيد المعتمد حتى استيفاء شروطها.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(status)));
    await _loadProjection();
  }

  Future<void> _openBook() async {
    final gateway = widget.gateway;
    if (gateway == null) {
      widget.onOpenFin08?.call();
      return;
    }
    await _navigator.currentState!.push<void>(MaterialPageRoute<void>(
      builder: (_) => Fin08MerchantBookScreen(
        gateway: gateway,
        amendmentGateway: widget.amendmentGateway,
        onOpenLedger: widget.ledgerGateway == null ? null : _openLedger,
      ),
    ));
    if (mounted) await _loadProjection();
  }

  void _openLedger(String relationshipId) {
    final gateway = widget.ledgerGateway;
    final actorId = widget.merchantId;
    if (gateway == null || actorId == null) return;
    _navigator.currentState!.push<void>(MaterialPageRoute<void>(
      builder: (_) => Fin13RelationshipLedgerScreen(
        gateway: gateway,
        relationshipId: relationshipId,
        actorId: actorId,
        role: ParticipantRole.merchant,
        batchGateway: widget.batchGateway,
        amendmentGateway: widget.amendmentGateway,
        creditGateway: widget.creditGateway,
      ),
    ));
  }

  void _showNotifications({MaqwatiNotificationEvent? booking}) {
    final gateway = widget.gateway;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: context.colors.card,
      builder: (_) => MaqwatiNotificationsSheet(
        gateway: (widget.merchantId?.isNotEmpty ?? false) &&
                gateway is NotificationInboxGateway
            ? gateway as NotificationInboxGateway
            : null,
        events: [
          if (booking != null) booking,
          ...financialNotificationEvents(_state.financialPreview.value),
        ],
      ),
    );
  }

  Future<void> _showSettings() => AccountSettingsSheet.open(
        context,
        accountName: widget.accountName,
        roleLabel: 'تاجر',
        onOpenWorkspaces: widget.gateway is Fin08HttpClaimsGateway
            ? () => _navigator.currentState!.push(MaterialPageRoute<void>(
                builder: (_) => StaffHubScreen(
                    gateway: widget.gateway as Fin08HttpClaimsGateway)))
            : null,
        onOpenStaff: widget.gateway is Fin08HttpClaimsGateway
            ? () => _navigator.currentState!.push(MaterialPageRoute<void>(
                builder: (_) => MerchantStaffScreen(
                    gateway: widget.gateway as Fin08HttpClaimsGateway)))
            : null,
        onOpenEngagement: widget.gateway is Fin08HttpClaimsGateway
            ? () => _navigator.currentState!.push(MaterialPageRoute<void>(
                builder: (_) => EngagementHubScreen(
                    gateway: widget.gateway as Fin08HttpClaimsGateway)))
            : null,
        onOpenSubscriptions: widget.gateway is Fin08HttpClaimsGateway
            ? () => _navigator.currentState!.push(MaterialPageRoute<void>(
                builder: (_) => SubscriptionsScreen(
                    gateway: widget.gateway as Fin08HttpClaimsGateway)))
            : null,
        onChangeTheme: widget.onToggleTheme,
        onOpenFin08:
            widget.gateway == null ? widget.onOpenFin08 : () => _openBook(),
        onLogout: widget.onLogout,
      );

  @override
  Widget build(BuildContext context) => SubscriptionNotificationsHost(
      navigatorKey: _navigator,
      gateway: widget.gateway is Fin08HttpClaimsGateway
          ? widget.gateway as Fin08HttpClaimsGateway
          : null,
      child: _buildWorkspace(context));

  Widget _buildWorkspace(BuildContext context) {
    final c = context.colors;
    final spaceHasInlineBack = _selectedIndex == 4 && _spaceHasInlineBack;
    final canReturnHome =
        _selectedIndex != 0 && _selectedCustomer == null && !spaceHasInlineBack;

    final projection = _projection;
    final verifiedCustomerMatches =
        projection?.verifiedCustomerMatches ?? widget.verifiedCustomerMatches;
    final verifiedTransferredClaimIds =
        projection?.verifiedTransferredClaimIds ??
            widget.verifiedTransferredClaimIds;
    return MaqwatiIncomingNotificationHost(
      event: widget.incomingNotification ??
          financialNotificationEvent(_cycle?.latestLiveNotification),
      bookingGateway: widget.gateway is BookingArrivalsGateway
          ? widget.gateway as BookingArrivalsGateway
          : null,
      bookingRole: ParticipantRole.merchant,
      bookingScope: widget.merchantId,
      onOpen: (event) => _showNotifications(
          booking: event.category == 'حجز' ? event : null),
      child: WorkspaceScaffold(
        navigatorKey: _navigator,
        navigationToken: (_selectedIndex, _selectedCustomer?.id),
        bottomBar: AppBottomBar(
          selectedIndex: _selectedIndex,
          onSelect: (index) {
            _navigator.currentState!.popUntil((route) => route.isFirst);
            setState(() {
              _selectedCustomer = null;
              _selectedIndex = index;
            });
          },
          onAdd: _showQuickAddSheet,
        ),
        page: PopScope(
          canPop: _selectedCustomer == null && !canReturnHome,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_selectedCustomer != null) {
              setState(() => _selectedCustomer = null);
            } else if (canReturnHome) {
              setState(() => _selectedIndex = 0);
            }
          },
          child: Column(children: [
            AppTopBar(
              isDark: widget.isDark,
              onSettingsTap: _showSettings,
              onNotificationsTap: _showNotifications,
              onThemeTap: widget.onToggleTheme,
              onBack: canReturnHome ? () => setState(() => _selectedIndex = 0) : null,
              accountName: widget.accountName,
            ),
            if (widget.gateway != null) _sourceBanner(c),
            Expanded(
              child: _workspace(
                verifiedCustomerMatches: verifiedCustomerMatches,
                verifiedTransferredClaimIds: verifiedTransferredClaimIds,
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _workspace({
    required List<VerifiedCustomerContactMatch> verifiedCustomerMatches,
    required Set<String> verifiedTransferredClaimIds,
  }) {
    if (widget.gateway != null && !_hasLoaded) {
      if (_loading) {
        return const Center(child: CircularProgressIndicator());
      }
      return _loadFailure();
    }
    return IndexedStack(
      index: switch (_selectedIndex) {
        0 => 0,
        1 => 1,
        3 => 2,
        4 => 3,
        _ => 0,
      },
      children: [
        HomeScreen(
          state: _state,
          onOpenMovements: () => setState(() => _selectedIndex = 1),
          onOpenCustomers: () => setState(() => _selectedIndex = 3),
          pendingAmendments: _pendingAmendments,
          amendmentsLoadFailed: _amendmentsLoadFailed,
          onOpenAmendments:
              widget.amendmentGateway == null ? null : _openAmendments,
        ),
        Column(children: [
          Expanded(
              child:
                  MerchantMovementsTab(state: _state, initialCurrency: null)),
          if (_cycle?.recordCursor != null)
            TextButton(
                onPressed: () => _cycle!.loadMoreRecords(),
                child: const Text('تحميل المزيد من الحركات'))
        ]),
        _selectedCustomer == null
            ? Column(children: [
                Expanded(
                    child: MerchantCustomersTab(
                  state: _state,
                  merchantId: widget.merchantId,
                  initialCurrency: null,
                  verifiedCustomerMatches: verifiedCustomerMatches,
                  verifiedClaimDecisions: widget.verifiedClaimDecisions,
                  verifiedTransferredClaimIds: verifiedTransferredClaimIds,
                  onRequestAddCustomer: widget.gateway != null
                      ? _addMerchantContact
                      : widget.readOnly ? widget.onOpenFin08 : null,
                  onOpenClaimsBook: widget.gateway != null ? _openBook : null,
                  onCustomerTap: (customer, currency) {
                    setState(() {
                      _selectedCustomer = customer;
                      _customerDetailCurrency = currency;
                    });
                  },
                )),
                if (_cycle?.contactCursor != null)
                  TextButton(
                      onPressed: () => _cycle!.loadMoreContacts(),
                      child: const Text('تحميل المزيد من العملاء'))
              ])
            : CustomerDetailsScreen(
                key: ValueKey('detail_${_selectedCustomer!.id}'),
                customer: _selectedCustomer!,
                state: _state,
                merchantId: widget.merchantId,
                initialCurrency: _customerDetailCurrency,
                claimsGateway: widget.gateway,
                // The live feed refreshes already paginated accounts in
                // place. A new snapshot would discard manually loaded pages.
                onClaimSaved: _cycle == null ? _loadProjection : null,
                onBack: () => setState(() => _selectedCustomer = null),
              ),
        MerchantSpaceTab(
          active: _selectedIndex == 4,
          onInlineBackChanged: (value) {
            if (value != _spaceHasInlineBack) {
              setState(() => _spaceHasInlineBack = value);
            }
          },
          state: _state,
          merchantId: widget.merchantId,
          bookingGateway: widget.gateway is BookingGateway
              ? widget.gateway as BookingGateway
              : null,
        ),
      ],
    );
  }

  Widget _loadFailure() {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: 48, color: c.muted),
            const SizedBox(height: 12),
            Text(
              _loadError == null
                  ? 'تعذر تحميل بيانات FIN08 من الخادم.'
                  : _errorText(_loadError!),
              textAlign: TextAlign.center,
              style: TextStyle(color: c.text, fontSize: 13),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('merchant_fin08_retry'),
              onPressed: _loading ? null : _loadProjection,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sourceBanner(AppThemeColors c) {
    if (_cycle != null) return FinancialOfflineBanner(state: _state);
    final error = _loadError;
    final hasError = error != null;
    return Container(
      key: const Key('merchant_fin08_source_banner'),
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 6),
      padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
      decoration: BoxDecoration(
        color: hasError ? c.danger.withValues(alpha: .08) : c.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: hasError ? c.danger : c.cardBorder),
      ),
      child: Row(
        children: [
          Icon(
            hasError ? Icons.error_outline : Icons.verified_user_outlined,
            color: hasError ? c.danger : c.petrol,
            size: 17,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasError
                      ? 'تعذر تحديث بيانات FIN08'
                      : 'FIN08 — بيانات حقيقية من الخادم، للقراءة فقط',
                  style: TextStyle(
                    color: hasError ? c.danger : c.petrol,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  hasError
                      ? _errorText(error)
                      : _loading
                          ? 'جارٍ تحديث بيانات FIN08…'
                          : _lastLoadedLabel,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.muted, fontSize: 9.5),
                ),
              ],
            ),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(9),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              key: const Key('merchant_fin08_refresh'),
              tooltip: 'تحديث بيانات FIN08',
              onPressed: _loadProjection,
              icon: Icon(Icons.refresh_rounded, color: c.petrol, size: 19),
            ),
        ],
      ),
    );
  }
}
