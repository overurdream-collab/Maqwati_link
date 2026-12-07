import '../theme/app_layout.dart';
import '../widgets/financial_queue_preview.dart';
import 'package:flutter/material.dart';
import 'package:decimal/decimal.dart';

import '../models/app_models.dart';
import 'merchant_financial_assistant_screen.dart';
import '../services/app_state.dart';
import '../services/fin15_amendment_gateway.dart';
import '../services/movement_calculator.dart';
import '../theme/app_colors.dart';
import '../theme/premium_tokens.dart';
import '../widgets/app_chrome.dart';
import '../widgets/finance_display.dart';
import '../widgets/home/hero_carousel.dart';
import '../widgets/home/new_currency_card.dart';
import 'merchant_approval_center_screen.dart';

/// Merchant home screen body only.
/// Top icons, theme switch and bottom navigation belong to MerchantAppShell
/// and must NOT be copied into subsequent screens (including Movement).
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.state,
    this.onOpenMovements,
    this.onOpenCustomers,
    this.pendingAmendments = const [],
    this.amendmentsLoadFailed = false,
    this.onOpenAmendments,
  });

  final AppState state;
  final VoidCallback? onOpenMovements;
  final VoidCallback? onOpenCustomers;
  final List<Fin15Amendment> pendingAmendments;
  final bool amendmentsLoadFailed;
  final VoidCallback? onOpenAmendments;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final PageController _currencyController =
      PageController(viewportFraction: .73, initialPage: 150);
  int _currencyPage = 0;

  @override
  void dispose() {
    _currencyController.dispose();
    super.dispose();
  }

  List<CurrencyCardData> _currencyData(List<MovementModel> movements) {
    final cards = <CurrencyCardData>[];
    for (final currency in CurrencyCode.values) {
      final debts = widget.state.serverTotals(currency)?.approvedDebts ??
          MovementCalculator.approvedDebts(
            movements,
            currency: currency,
          );
      final payments = widget.state.serverTotals(currency)?.approvedPayments ??
          MovementCalculator.approvedPayments(
            movements,
            currency: currency,
          );
      final pending = widget.state.serverTotals(currency)?.pendingDebts ??
          MovementCalculator.pendingTotal(
            movements,
            currency: currency,
          );
      final unknown = widget.state.financialGateway != null &&
          widget.state.financialPreview.value['_unknown_balances'] == true;
      final debtDouble = double.tryParse(debts.toString()) ?? 0;
      final paidDouble = double.tryParse(payments.toString()) ?? 0;
      final ratio = debtDouble <= 0
          ? double.nan
          : (paidDouble / debtDouble).clamp(0.0, 1.0).toDouble();
      cards.add(
        CurrencyCardData(
          currency: currency,
          debts: unknown ? '—' : FinanceDisplay.amount(debts),
          balance: unknown ? '—' : FinanceDisplay.amount(debts - payments),
          isCredit: (debts - payments) < Decimal.zero,
          payments: unknown ? '—' : FinanceDisplay.amount(payments),
          pending: unknown ? '—' : FinanceDisplay.amount(pending),
          collectionRate: ratio,
        ),
      );
    }
    return cards;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.state.financialTotals,
        widget.state.financialPreview,
        widget.state.movements,
        widget.state.customers,
        widget.state.relationships,
        widget.state.merchantContacts,
        widget.state.merchantPendingDebts,
        widget.state.merchantPendingPayments,
      ]),
      builder: (context, _) {
        final movements = widget.state.movements.value;
        final currencies = _currencyData(movements);
        // These are request buckets only. A pending item stays yellow until
        // the party that owns the next decision resolves it on the server.
        final pending = [...widget.state.pendingMovements]
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        final needsReview = pending
            .where((m) => m.createdByRole == ParticipantRole.customer)
            .toList();
        final waitingForClient = pending
            .where((m) => m.createdByRole == ParticipantRole.merchant)
            .toList();
        final pendingRelationships = widget.state.pendingRelationships;
        final incomingRelationships = pendingRelationships
            .where((r) => r.createdByRole == ParticipantRole.customer)
            .toList();
        final outgoingRelationships = pendingRelationships
            .where((r) => r.createdByRole == ParticipantRole.merchant)
            .toList();
        final privateClaims = <_HomePendingClaim>[
          for (final debt in widget.state.merchantPendingDebts.value)
            _HomePendingClaim(
              contactId: debt.contactId,
              amount: debt.amount,
              currency: debt.currency,
              createdAt: debt.createdAt,
              type: MovementType.debt,
            ),
          for (final payment in widget.state.merchantPendingPayments.value)
            _HomePendingClaim(
              contactId: payment.contactId,
              amount: payment.amount,
              currency: payment.currency,
              createdAt: payment.createdAt,
              type: MovementType.payment,
            ),
        ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        final actionItems = <_HomeActionItem>[
          for (final movement in needsReview)
            _HomeActionItem.forMovement(movement),
          for (final relationship in incomingRelationships)
            _HomeActionItem.forRelationship(relationship),
          for (final amendment in widget.pendingAmendments)
            if (amendment.pending) _HomeActionItem.forAmendment(amendment),
        ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        final waitingItems = <_HomeWaitingItem>[
          for (final claim in privateClaims)
            _HomeWaitingItem.forPrivateClaim(claim),
          for (final movement in waitingForClient)
            _HomeWaitingItem.forMovement(movement),
          for (final relationship in outgoingRelationships)
            _HomeWaitingItem.forRelationship(relationship),
        ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        final visibleActionItems = actionItems.take(5).toList(growable: false);
        final visibleWaitingItems =
            waitingItems.take(5).toList(growable: false);
        final c = context.colors;
        return ListView(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 24),
          children: [
            const HeroCarousel(),
            const SizedBox(height: 21),
            const AppSectionTitle(title: 'أرصدة المتجر'),
            const SizedBox(height: 10),
            SizedBox(
              height: AppLayout.financialCardHeight(context) + 10,
              child: PageView.builder(
                controller: _currencyController,
                itemCount: currencies.length * 101,
                onPageChanged: (index) =>
                    setState(() => _currencyPage = index % currencies.length),
                itemBuilder: (context, index) => AnimatedScale(
                  scale: _currencyPage == index % currencies.length ? 1 : .89,
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  child: NewCurrencyCard(
                      data: currencies[index % currencies.length]),
                ),
              ),
            ),
            const SizedBox(height: 11),
            _buildDots(c, currencies.length),
            const SizedBox(height: 24),
            if (widget.state.financialGateway != null)
              FinancialQueuePreview(state: widget.state)
            else ...[
              AppSectionTitle(
                title: 'تحتاج إلى إجراء',
                trailing: actionItems.isEmpty
                    ? null
                    : TextButton(
                        key: const Key('home_show_all_actions'),
                        onPressed: () => _openApprovalCenter(0),
                        child: const Text('الاطلاع على الكل'),
                      ),
              ),
              const SizedBox(height: 10),
              if (widget.amendmentsLoadFailed) ...[
                _amendmentsWarning(c),
                const SizedBox(height: 8),
              ],
              if (actionItems.isEmpty)
                _emptyState('لا توجد إجراءات معلقة حالياً', c)
              else
                for (final item in visibleActionItems) ...[
                  _actionCard(item, c),
                  const SizedBox(height: 8),
                ],
              const SizedBox(height: 24),
              AppSectionTitle(
                title: 'في انتظار الموافقات',
                trailing: waitingItems.isEmpty
                    ? null
                    : TextButton(
                        key: const Key('home_show_all_waiting'),
                        onPressed: () => _openApprovalCenter(1),
                        child: const Text('الاطلاع على الكل'),
                      ),
              ),
              const SizedBox(height: 10),
              if (waitingItems.isEmpty)
                _emptyState('لا توجد طلبات معلقة', c)
              else
                AppSurface(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Column(
                    children: [
                      for (var i = 0; i < visibleWaitingItems.length; i++) ...[
                        if (i > 0) Divider(color: c.cardBorder, height: 1),
                        _waitingItemRow(visibleWaitingItems[i], c),
                      ],
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 28),
            const AppSectionTitle(title: 'الخدمات الذكية'),
            const SizedBox(height: 10),
            _assistantBanner(c),
            const SizedBox(height: 22),
          ],
        );
      },
    );
  }

  Widget _buildDots(AppThemeColors c, int count) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < count; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: _currencyPage == i ? 20 : 6,
              height: 6,
              decoration: BoxDecoration(
                color: _currencyPage == i ? c.petrol : c.cardBorder,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
        ],
      );

  Widget _emptyState(String text, AppThemeColors c) => AppSurface(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: Text(text, style: TextStyle(fontSize: 12, color: c.muted)),
        ),
      );

  String _customerName(String id) {
    for (final customer in widget.state.customers.value) {
      if (customer.id == id) return customer.name;
    }
    for (final contact in widget.state.merchantContacts.value) {
      if (contact.id == id) return contact.name;
    }
    return 'عميل';
  }

  void _openApprovalCenter([int initialView = 0]) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MerchantApprovalCenterScreen(
          state: widget.state,
          initialView: initialView,
        ),
      ),
    );
  }

  Widget _actionCard(_HomeActionItem item, AppThemeColors c) =>
      switch (item.kind) {
        _HomeActionKind.movement => _movementActionCard(item.movement!, c),
        _HomeActionKind.relationship =>
          _relationshipActionCard(item.relationship!, c),
        _HomeActionKind.amendment => _amendmentActionCard(item.amendment!, c),
      };

  Widget _movementActionCard(MovementModel m, AppThemeColors c) => AppSurface(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _avatar(_customerName(m.customerId), c),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _customerName(m.customerId),
                    style: TextStyle(
                      color: c.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'التاريخ: ${_date(m.createdAt)}',
                    style: TextStyle(color: c.muted, fontSize: 10),
                  ),
                  Text(
                    'طلب من العميل: ${m.type == MovementType.debt ? 'إضافة دين' : 'تسديد'}',
                    style: TextStyle(color: c.muted, fontSize: 10),
                  ),
                  const SizedBox(height: 8),
                  _reviewButton(
                    key: Key('home_review_${m.id}'),
                    c: c,
                    onPressed: () => _openApprovalCenter(),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 7),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${FinanceDisplay.amount(m.amount)} ${FinanceDisplay.currencySymbol(m.currency)}',
                  style: TextStyle(
                    color: c.petrol,
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 5),
                _pendingPill(c, 'عالقة'),
              ],
            ),
          ],
        ),
      );

  Widget _relationshipActionCard(
          RelationshipModel relation, AppThemeColors c) =>
      AppSurface(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _avatar(_customerName(relation.customerId), c,
                icon: Icons.person_add_alt_1_rounded),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _customerName(relation.customerId),
                    style: TextStyle(
                      color: c.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'التاريخ: ${_date(relation.createdAt)}',
                    style: TextStyle(color: c.muted, fontSize: 10),
                  ),
                  Text(
                    'طلب ارتباط جديد — يحتاج قرارك',
                    style: TextStyle(color: c.muted, fontSize: 10),
                  ),
                  const SizedBox(height: 8),
                  _reviewButton(
                    key: Key('home_review_relationship_${relation.id}'),
                    c: c,
                    onPressed: () => _openApprovalCenter(),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 7),
            _pendingPill(c, 'عالقة'),
          ],
        ),
      );

  Widget _amendmentActionCard(Fin15Amendment amendment, AppThemeColors c) {
    final name = (amendment.customerName ?? 'عميل').trim();
    return AppSurface(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _avatar(name, c, icon: Icons.edit_note_rounded),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.isEmpty ? 'عميل' : name,
                  style: TextStyle(
                    color: c.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'التاريخ: ${_date(amendment.createdAt)}',
                  style: TextStyle(color: c.muted, fontSize: 10),
                ),
                Text(
                  'طلب تعديل دين: ${FinanceDisplay.amount(amendment.oldAmount)} ← '
                  '${FinanceDisplay.amount(amendment.proposedAmount)} '
                  '${FinanceDisplay.currencySymbol(amendment.currency)}',
                  style: TextStyle(color: c.muted, fontSize: 10),
                ),
                Text(
                  'السبب: ${amendment.reason}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c.muted, fontSize: 10),
                ),
                if (widget.onOpenAmendments != null) ...[
                  const SizedBox(height: 8),
                  _reviewButton(
                    key: Key('home_review_amendment_${amendment.id}'),
                    c: c,
                    onPressed: widget.onOpenAmendments,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 7),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${FinanceDisplay.amount(amendment.proposedAmount)} '
                '${FinanceDisplay.currencySymbol(amendment.currency)}',
                style: TextStyle(
                  color: c.petrol,
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 5),
              _pendingPill(c, 'عالقة'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _avatar(String name, AppThemeColors c, {IconData? icon}) =>
      CircleAvatar(
        radius: 20,
        backgroundColor: c.pale,
        child: icon != null
            ? Icon(icon, color: c.petrol, size: 20)
            : Text(
                _initial(name),
                style: TextStyle(color: c.petrol, fontWeight: FontWeight.bold),
              ),
      );

  Widget _reviewButton({
    required Key key,
    required AppThemeColors c,
    required VoidCallback? onPressed,
  }) =>
      OutlinedButton.icon(
        key: key,
        onPressed: onPressed,
        icon: const Icon(Icons.fact_check_outlined, size: 15),
        label: const Text('مراجعة', style: TextStyle(fontSize: 10)),
        style: OutlinedButton.styleFrom(
          foregroundColor: c.petrol,
          side: BorderSide(color: c.cardBorder),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          minimumSize: const Size(0, 30),
        ),
      );

  Widget _amendmentsWarning(AppThemeColors c) => Container(
        key: const Key('home_amendments_error'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: c.danger.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c.danger),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, color: c.danger, size: 17),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                'تعذر تحميل طلبات تعديل الديون. حدّث الصفحة للمحاولة مجددًا.',
                style: TextStyle(color: c.danger, fontSize: 10),
              ),
            ),
          ],
        ),
      );

  Widget _pendingPill(AppThemeColors c, String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: c.pendingBackground,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label,
            style: TextStyle(
              color: c.pendingText,
              fontSize: 8,
              fontWeight: FontWeight.w800,
            )),
      );

  Widget _waitingItemRow(_HomeWaitingItem item, AppThemeColors c) =>
      switch (item.kind) {
        _HomeWaitingKind.privateClaim =>
          _privateClaimRow(item.privateClaim!, c),
        _HomeWaitingKind.movement => _waitingMovementRow(item.movement!, c),
        _HomeWaitingKind.relationship =>
          _waitingRelationshipRow(item.relationship!, c),
      };

  Widget _privateClaimRow(_HomePendingClaim claim, AppThemeColors c) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            _avatar(_customerName(claim.contactId), c),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _customerName(claim.contactId),
                    style: TextStyle(
                      color: c.text,
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                  Text(
                    _date(claim.createdAt),
                    style: TextStyle(color: c.muted, fontSize: 9),
                  ),
                  Text(
                    claim.type == MovementType.debt
                        ? 'دين خاص — بانتظار العميل'
                        : 'تسديد خاص — بانتظار العميل',
                    style: TextStyle(color: c.muted, fontSize: 9),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${FinanceDisplay.amount(claim.amount)} '
                  '${FinanceDisplay.currencySymbol(claim.currency)}',
                  style: TextStyle(
                    color: c.petrol,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 3),
                _pendingPill(c, 'عالقة'),
              ],
            ),
          ],
        ),
      );

  Widget _waitingMovementRow(MovementModel m, AppThemeColors c) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            _avatar(_customerName(m.customerId), c),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_customerName(m.customerId),
                      style: TextStyle(
                        color: c.text,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      )),
                  Text(_date(m.createdAt),
                      style: TextStyle(
                        color: c.muted,
                        fontSize: 9,
                      )),
                  Text(
                    m.type == MovementType.debt
                        ? 'دين — بانتظار العميل'
                        : 'تسديد — بانتظار العميل',
                    style: TextStyle(color: c.muted, fontSize: 9),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${FinanceDisplay.amount(m.amount)} ${FinanceDisplay.currencySymbol(m.currency)}',
                  style: TextStyle(
                    color: c.petrol,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 3),
                _pendingPill(c, 'عالقة'),
              ],
            ),
          ],
        ),
      );

  Widget _waitingRelationshipRow(
          RelationshipModel relation, AppThemeColors c) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            _avatar(_customerName(relation.customerId), c,
                icon: Icons.person_add_alt_1_rounded),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_customerName(relation.customerId),
                      style: TextStyle(
                        color: c.text,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      )),
                  Text(_date(relation.createdAt),
                      style: TextStyle(color: c.muted, fontSize: 9)),
                  Text(
                    'طلب ارتباط — بانتظار العميل',
                    style: TextStyle(color: c.muted, fontSize: 9),
                  ),
                ],
              ),
            ),
            _pendingPill(c, 'عالقة'),
          ],
        ),
      );

  String _initial(String name) {
    final trimmed = name.trim();
    return trimmed.isEmpty ? '؟' : trimmed.substring(0, 1);
  }

  String _date(DateTime date) =>
      '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}';

  Widget _assistantBanner(AppThemeColors c) => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) =>
                  MerchantFinancialAssistantScreen(state: widget.state),
            ),
          ),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: context.premium.hero,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: context.premium.shadow,
                  blurRadius: 15,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: const Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: Colors.white24,
                  child: Icon(
                    Icons.account_balance_wallet_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('المساعد المالي الذكي',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          )),
                      SizedBox(height: 4),
                      Text(
                        'افهم وضعك المالي، واتخذ قرارات أفضل، وجنّب نفسك الخسارة.',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 10,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.arrow_back_ios_new_rounded,
                    color: Colors.white, size: 16),
              ],
            ),
          ),
        ),
      );
}

enum _HomeActionKind { movement, relationship, amendment }

class _HomeActionItem {
  const _HomeActionItem._({
    required this.kind,
    required this.createdAt,
    this.movement,
    this.relationship,
    this.amendment,
  });

  factory _HomeActionItem.forMovement(MovementModel movement) =>
      _HomeActionItem._(
        kind: _HomeActionKind.movement,
        createdAt: movement.createdAt,
        movement: movement,
      );

  factory _HomeActionItem.forRelationship(RelationshipModel relationship) =>
      _HomeActionItem._(
        kind: _HomeActionKind.relationship,
        createdAt: relationship.createdAt,
        relationship: relationship,
      );

  factory _HomeActionItem.forAmendment(Fin15Amendment amendment) =>
      _HomeActionItem._(
        kind: _HomeActionKind.amendment,
        createdAt: amendment.createdAt,
        amendment: amendment,
      );

  final _HomeActionKind kind;
  final DateTime createdAt;
  final MovementModel? movement;
  final RelationshipModel? relationship;
  final Fin15Amendment? amendment;
}

enum _HomeWaitingKind { privateClaim, movement, relationship }

class _HomeWaitingItem {
  const _HomeWaitingItem._({
    required this.kind,
    required this.createdAt,
    this.privateClaim,
    this.movement,
    this.relationship,
  });

  factory _HomeWaitingItem.forPrivateClaim(_HomePendingClaim claim) =>
      _HomeWaitingItem._(
        kind: _HomeWaitingKind.privateClaim,
        createdAt: claim.createdAt,
        privateClaim: claim,
      );

  factory _HomeWaitingItem.forMovement(MovementModel movement) =>
      _HomeWaitingItem._(
        kind: _HomeWaitingKind.movement,
        createdAt: movement.createdAt,
        movement: movement,
      );

  factory _HomeWaitingItem.forRelationship(RelationshipModel relationship) =>
      _HomeWaitingItem._(
        kind: _HomeWaitingKind.relationship,
        createdAt: relationship.createdAt,
        relationship: relationship,
      );

  final _HomeWaitingKind kind;
  final DateTime createdAt;
  final _HomePendingClaim? privateClaim;
  final MovementModel? movement;
  final RelationshipModel? relationship;
}

class _HomePendingClaim {
  const _HomePendingClaim({
    required this.contactId,
    required this.amount,
    required this.currency,
    required this.createdAt,
    required this.type,
  });

  final String contactId;
  final Decimal amount;
  final CurrencyCode currency;
  final DateTime createdAt;
  final MovementType type;
}
