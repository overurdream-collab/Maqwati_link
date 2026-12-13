import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:decimal/decimal.dart';
import '../models/app_models.dart';
import '../models/merchant_pending_models.dart';
import '../models/financial_totals.dart';
import 'app_state.dart';
import 'offline/financial_vault.dart';
import 'fin08_api_client.dart';

Map<String, dynamic> financialMap(dynamic value) =>
    Map<String, dynamic>.from(value as Map);
List<Map<String, dynamic>> financialRows(dynamic value) =>
    (value as List? ?? []).map(financialMap).toList();
MovementModel financialMovement(Map<String, dynamic> row,
    {required bool merchant, required String subject}) {
  final role = row['created_by_role'] == 'merchant'
      ? ParticipantRole.merchant
      : ParticipantRole.customer;
  return MovementModel(
      id: row['source'] == 'claim'
          ? 'fin08-claim:${row['id']}'
          : 'fin13:${row['relationship_id']}:${row['id']}',
      relationshipId:
          row['relationship_id'] as String? ?? 'private:${row['contact_id']}',
      merchantId: row['merchant_id'] as String,
      customerId: merchant ? row['contact_id'] as String : subject,
      amount: Decimal.parse(row['amount'] as String),
      currency: switch (row['currency']) {
        'YER' => CurrencyCode.yer,
        'SAR' => CurrencyCode.sar,
        'USD' => CurrencyCode.usd,
        _ => throw const FormatException('currency')
      },
      type: row['type'] == 'payment' ? MovementType.payment : MovementType.debt,
      createdBy: row['created_by'] as String,
      createdByRole: role,
      createdAt:
          DateTime.parse((row['occurred_at'] ?? row['created_at']) as String),
      description: row['description'] as String?,
      pendingReason: row['pending_reason'] as String?,
      nextActor: row['next_actor'] as String?,
      localState: row['local_state'] as String?,
      approvals: const [],
      statusOverride: switch (row['status']) {
        'approved' => MovementStatus.approved,
        'rejected' => MovementStatus.rejected,
        'superseded' => MovementStatus.cancelled,
        _ => MovementStatus.pending
      });
}

/// Bounded initial pages + a durable, commit-ordered delta cursor. The server is
/// authoritative; a delta updates known rows by identity, never appends duplicates.
class FinancialSyncController extends ChangeNotifier {
  FinancialSyncController(
      {required this.gateway,
      required this.state,
      required this.subject,
      required this.merchant}) {
    state.financialGateway = gateway;
    state.financialMerchant = merchant;
    state.financialSubject = subject;
  }
  final Fin08HttpClaimsGateway gateway;
  final AppState state;
  final String subject;
  final bool merchant;
  final Map<String, Map<String, dynamic>> contacts = {}, records = {};
  String? _cursor, recordCursor, contactCursor;
  final Set<String> _manualRecords = {};
  FinancialVault? _vault;
  StreamSubscription<Map<String, dynamic>>? _localSubscription;
  List<Map<String, dynamic>> _localEntries = [];
  bool _loadingLocal = false, _localAgain = false;
  Future<void> _localChanged() async {
    if (_loadingLocal) {
      _localAgain = true;
      return;
    }
    _loadingLocal = true;
    do {
      _localAgain = false;
      _localEntries = await _vault?.visibleEntries() ?? [];
      if (_vault != null)
        state.financialPreview.value = Map.unmodifiable({
          ...state.financialPreview.value,
          'credit_warnings': await _vault!.creditWarnings()
        });
      for (final row in _localEntries) {
        final body = Map<String, dynamic>.from(row['body'] as Map);
        if (body['contact_id'] is String)
          body['contact_id'] =
              await _vault!.resolveContact(body['contact_id'] as String);
        row['body'] = body;
      }
      if (_disposed) break;
      _apply({});
      notifyListeners();
    } while (_localAgain && !_disposed);
    _loadingLocal = false;
  }

  Future<void> _persist() async {
    if (_vault == null || _cursor == null) return;
    await _vault!.saveSnapshot({
      ...state.financialPreview.value,
      'change_cursor': _cursor,
      'contacts': {
        'items': contacts.values.toList(),
        'next_cursor': contactCursor
      },
      'records': {
        'items': records.values.toList(),
        'next_cursor': recordCursor
      },
      'cached_at': DateTime.now().toUtc().toIso8601String()
    });
    await _vault!.reconcile(contacts.keys.toSet(),
        records.values.map((r) => r['id'] as String).toSet());
  }

  void _snapshot(Map<String, dynamic> data) {
    contacts.clear();
    records.clear();
    _manualRecords.clear();
    _mergeContacts(data['contacts']?['items']);
    _mergeRecords(data['records']?['items']);
    for (final name in ['needs_action', 'waiting'])
      _mergeRecords((data['home_queues']?[name] ?? data[name])?['items']);
    _cursor = data['change_cursor'] as String?;
    recordCursor = data['records']?['next_cursor'] as String?;
    contactCursor = data['contacts']?['next_cursor'] as String?;
    state.financialPreview.value = Map.unmodifiable({
      if (state.financialPreview.value['notifications'] != null)
        'notifications': state.financialPreview.value['notifications'],
      if (state.financialPreview.value['credit_warnings'] != null)
        'credit_warnings': state.financialPreview.value['credit_warnings'],
      ...data
    });
    _apply(data);
  }

  bool _disposed = false, _running = false, connected = false;
  Object? error;
  // Session-only. Cached history and initial snapshots never trigger a banner.
  Map<String, dynamic>? latestLiveNotification;
  DateTime? loadedAt;
  int _generation = 0;
  String _rowKey(Map<String, dynamic> row) => '${row['source']}:${row['id']}';
  Future<void> start() async {
    if (_running || _disposed) {
      await refresh();
      return;
    }
    _running = true;
    if (gateway.vault != null) {
      _vault = await gateway.vault!;
      await _localChanged();
      _vault!.addListener(_onVault);
      final saved = await _vault!.snapshot();
      _snapshot(saved ?? {'_unknown_balances': true, 'currencies': []});
      _localSubscription = gateway.localFinancialEvents.listen((event) {
        if (event['uploaded'] == true) {
          // The durable feed delivers canonical facts.
          if (_cursor == null) unawaited(refresh().catchError((_) {}));
        }
      });
      notifyListeners();
      unawaited(_listen());
    } else {
      await refresh();
      unawaited(_listen());
    }
  }

  void _onVault() {
    unawaited(_localChanged());
  }

  Future<void> refresh() async {
    final generation = ++_generation;
    var data = await gateway.sendCycle('snapshot', query: {'home_sections': '1'});
    if (_disposed || generation != _generation) return;
    if (data['_offline'] == true && _vault != null)
      data = {...(await _vault!.snapshot() ?? data), '_offline': true};
    if (_disposed || generation != _generation) return;
    connected = data['_offline'] != true && data['change_cursor'] != null;
    _snapshot(data);
    error = null;
    if (connected) await _persist();
    notifyListeners();
  }

  void _mergeContacts(dynamic rows) {
    for (final c in financialRows(rows)) {
      contacts[c['contact_id'] as String] = c;
    }
  }

  void _mergeRecords(dynamic rows) {
    for (final row in financialRows(rows)) {
      if (row['source'] == 'relationship' || row['local_state'] != null)
        continue;
      records[_rowKey(row)] = row;
      final id = row['contact_id'] as String;
      if (!contacts.containsKey(id))
        contacts[id] = {
          'contact_id': id,
          'merchant_id': row['merchant_id'],
          'name': row['contact_name'],
          'phone': row['contact_phone'] ?? '',
          'customer_id': row['customer_id'],
          'merchant_name': row['merchant_name'],
          'relationship_id': row['relationship_id'],
          'relationship_status': row['relationship_status'],
          'relationship_created_at': row['created_at'],
          'relationship_created_by_role': 'merchant',
          'created_at': row['created_at'],
          'currencies': row['contact_currencies'] ?? []
        };
    }
  }

  Future<void> _listen() async {
    while (!_disposed) {
      try {
        if (_cursor == null || !connected) {
          await refresh();
          if (!connected) {
            await Future<void>.delayed(const Duration(seconds: 1));
            continue;
          }
        }
        final generation = _generation;
        final data = await gateway
            .sendCycle('changes', query: {'after': _cursor!, 'wait': '10', 'home_sections': '1'});
        if (_disposed) break;
        if (generation != _generation) continue;
        if (data['reset_required'] == true) {
          await refresh();
          gateway.publishFinancialChanges({'reset': true});
          continue;
        }
        if ((data['events'] as List? ?? []).isEmpty) {
          _cursor = data['change_cursor'] as String;
          if (!connected) {
            connected = true;
            state.financialPreview.value = Map.unmodifiable(
                {...state.financialPreview.value, 'connected': true});
            notifyListeners();
          }
          continue; // Idle polls do not rewrite the vault or rebuild the ledger.
        }
        for (final id in data['removed_contacts'] as List? ?? []) {
          contacts.remove(id);
          records.removeWhere((_, row) => row['contact_id'] == id);
        }
        _mergeContacts(data['contacts']);
        _mergeRecords(data['items']);
        if (records.length > 500) {
          final ordered = records.values.toList()
            ..sort((a, b) => (b['created_at'] as String)
                .compareTo(a['created_at'] as String));
          final keep = ordered.take(500).map(_rowKey).toSet();
          records.removeWhere(
              (k, _) => !keep.contains(k) && !_manualRecords.contains(k));
        }
        if (data['needs_action'] != null || data['home_queues'] != null)
          state.financialPreview.value = Map.unmodifiable({
            ...state.financialPreview.value,
            'home_queues': data['home_queues'],
            'needs_action': data['needs_action'],
            'waiting': data['waiting'],
            'queue_counts': data['queue_counts']
          });
        _apply(data);
        _cursor = data['change_cursor'] as String;
        connected = true;
        state.financialPreview.value = Map.unmodifiable(
            {...state.financialPreview.value, 'connected': true});
        error = null;
        if ((data['events'] as List? ?? []).isNotEmpty) {
          final notices = <String, Map<String, dynamic>>{
            for (final n
                in financialRows(state.financialPreview.value['notifications']))
              n['id'] as String: n
          };
          Map<String, dynamic>? newest;
          final changedContacts = {
            for (final event in financialRows(data['events']))
              if (event['source'] == 'contact') event['contact_id'],
          };
          for (final row in financialRows(data['items'])) {
            final id = '${row['source']}:${row['id']}:${row['status']}';
            if (notices.containsKey(id)) continue;
            newest = notices[id] = {
              'id': id,
              'title':
                  '${row['type'] == 'debt' ? 'دين' : 'تسديد'} — ${row['status'] == 'approved' ? 'معتمد' : row['status'] == 'rejected' ? 'مرفوض' : 'بانتظار الموافقة'}',
              'message':
                  '${row['amount']} ${row['currency']} • ${merchant ? row['contact_name'] : row['merchant_name']}',
              'received_at': DateTime.now().toUtc().toIso8601String()
            };
          }
          for (final row in financialRows(data['contacts'])) {
            if (row['relationship_id'] == null ||
                !changedContacts.contains(row['contact_id'])) continue;
            final pending = row['relationship_status'] == 'pending';
            // Only the receiving party gets a new-request alert. The sender
            // still sees the request and count in the canonical home queue.
            if (pending &&
                row['relationship_created_by_role'] !=
                    (merchant ? 'customer' : 'merchant')) continue;
            final id =
                'relationship:${row['relationship_id']}:${row['relationship_status']}';
            if (notices.containsKey(id)) continue;
            notices[id] = {
              'id': id,
              'title': pending ? 'وصل طلب ارتباط جديد' : 'تحديث الارتباط المالي',
              'message': pending
                  ? 'افتح طلبات الارتباط في الرئيسية لمراجعة الطلب وحالته الحالية.'
                  : 'راجع حالة الارتباط في حسابك.',
              'received_at': DateTime.now().toUtc().toIso8601String()
            };
            newest ??= notices[id];
          }
          if (newest != null) latestLiveNotification = Map.unmodifiable(newest);
          final sortedNotices = notices.values.toList()
            ..sort((a, b) => (b['received_at'] as String)
                .compareTo(a['received_at'] as String));
          state.financialPreview.value = Map.unmodifiable({
            ...state.financialPreview.value,
            'notifications': sortedNotices.take(50).toList()
          });
          gateway.publishFinancialChanges(data);
          notifyListeners();
          await _persist();
        }
      } catch (e) {
        if (_disposed) break;
        connected = false;
        error = e;
        notifyListeners();
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }

  Future<void> loadMoreRecords() async {
    final cursor = recordCursor;
    if (cursor == null) return;
    final data = await gateway
        .sendCycle('records', query: {'cursor': cursor, 'limit': '50'});
    if (_disposed) return;
    _mergeRecords(data['items']);
    _manualRecords.addAll(financialRows(data['items']).map(_rowKey));
    recordCursor = data['next_cursor'] as String?;
    _apply({});
    notifyListeners();
  }

  Future<void> loadMoreContacts() async {
    final cursor = contactCursor;
    if (cursor == null) return;
    final data = await gateway
        .sendCycle('contacts', query: {'cursor': cursor, 'limit': '50'});
    if (_disposed) return;
    _mergeContacts(data['items']);
    contactCursor = data['next_cursor'] as String?;
    _apply({});
    notifyListeners();
  }

  void _apply(Map<String, dynamic> data) {
    loadedAt = DateTime.now();
    final visibleContacts = Map<String, Map<String, dynamic>>.from(contacts);
    final visibleRecords = Map<String, Map<String, dynamic>>.from(records);
    for (final row in _localEntries) {
      final body = Map<String, dynamic>.from(row['body'] as Map),
          response = row['response'] as Map?;
      final id =
          (response?['operation_id'] ?? response?['id'] ?? row['id']) as String;
      if (row['route'] == 'v1/merchant/contacts') {
        visibleContacts.putIfAbsent(
            id,
            () => {
                  'contact_id': id,
                  'merchant_id': subject,
                  'name': body['name'],
                  'phone': body['phone'],
                  'created_at': row['created_at'],
                  'currencies': [],
                  'local_state': row['state']
                });
        continue;
      }
      final source =
          row['route'] == 'v1/merchant/claims' ? 'claim' : 'operation';
      final relationship = (row['route'] as String).split('/');
      final relationId = source == 'operation' ? relationship[2] : null;
      final match = visibleContacts.values
          .where((c) => source == 'claim'
              ? c['contact_id'] == body['contact_id']
              : c['relationship_id'] == relationId)
          .firstOrNull;
      if (visibleRecords.containsKey('$source:$id')) continue;
      final contactId = match?['contact_id'] ?? body['contact_id'];
      if (contactId == null) continue;
      visibleRecords['$source:$id'] = {
        ...body,
        'id': id,
        'source': source,
        'contact_id': contactId,
        'merchant_id': match?['merchant_id'] ?? subject,
        'created_by': subject,
        'created_by_role': merchant ? 'merchant' : 'customer',
        'created_at': row['created_at'],
        'occurred_at': body['occurred_at'] ?? row['created_at'],
        'status': 'pending',
        'relationship_id': match?['relationship_id'],
        'local_state': row['state'],
        'pending_reason': 'upload'
      };
    }
    final localRows = visibleRecords.values
        .where((r) => r['local_state'] != null)
        .map((r) => {
              ...r,
              'pending_reason': r['local_state'] == 'needs_review'
                  ? 'local_review'
                  : 'upload',
              'contact_name': visibleContacts[r['contact_id']]?['name'],
              'merchant_name': visibleContacts[r['contact_id']]
                  ?['merchant_name']
            })
        .toList();
    final previous = state.financialPreview.value;
    final canonicalWaiting = financialRows(previous['waiting']?['items'])
        .where((r) => r['local_state'] == null)
        .toList();
    final waiting = [...canonicalWaiting, ...localRows]..sort((a, b) =>
        (b['created_at'] as String).compareTo(a['created_at'] as String));
    state.financialPreview.value = Map.unmodifiable({
      ...previous,
      if (data['currencies'] != null) 'currencies': data['currencies'],
      'connected': connected,
      'local_pending':
          _localEntries.where((r) => r['state'] != 'acknowledged').length,
      'local_review':
          _localEntries.where((r) => r['state'] == 'needs_review').toList(),
      'local_records': localRows,
      'waiting': {
        ...(previous['waiting'] as Map? ?? {}),
        'items': waiting.take(5).toList()
      }
    });
    final all = visibleContacts.values.toList();
    if (merchant)
      state.customers.value = List.unmodifiable(all.map((c) => CustomerModel(
          id: c['contact_id'] as String,
          name: c['name'] as String,
          phone: c['phone'] as String? ?? '',
          primaryCurrency: CurrencyCode.yer,
          createdAt: DateTime.parse(c['created_at'] as String),
          updatedAt: loadedAt!,
          profileData: Map.unmodifiable({
            'source': 'financial_server',
            'registered': c['customer_id'] != null,
            'registration_checked': c['local_state'] == null,
          }))));
    state.relationships.value = List.unmodifiable(all
        .where((c) => c['relationship_id'] != null)
        .map((c) => RelationshipModel(
            id: c['relationship_id'] as String,
            merchantId: c['merchant_id'] as String,
            customerId: merchant ? c['contact_id'] as String : subject,
            createdBy: c['relationship_created_by_role'] == 'customer'
                ? (c['customer_id'] as String? ?? subject)
                : c['merchant_id'] as String,
            createdByRole: c['relationship_created_by_role'] == 'customer'
                ? ParticipantRole.customer
                : ParticipantRole.merchant,
            createdAt: DateTime.parse(c['relationship_created_at'] as String? ??
                c['created_at'] as String),
            approvals: const [],
            statusOverride: switch (c['relationship_status']) {
              'approved' => RelationshipStatus.approved,
              'rejected' => RelationshipStatus.rejected,
              _ => RelationshipStatus.pending
            })));
    final sorted = visibleRecords.values.toList()
      ..sort((a, b) => DateTime.parse(b['created_at'] as String)
          .compareTo(DateTime.parse(a['created_at'] as String)));
    state.movements.value = List.unmodifiable(sorted.map(
        (r) => financialMovement(r, merchant: merchant, subject: subject)));
    final totals = <String, List<FinancialCurrencyTotals>>{
      if (state.financialTotals.value['*'] != null)
        '*': state.financialTotals.value['*']!
    };
    if (data['currencies'] != null)
      totals['*'] = financialRows(data['currencies'])
          .map(FinancialCurrencyTotals.new)
          .toList();
    for (final c in all) {
      totals[merchant
              ? c['contact_id'] as String
              : c['merchant_id'] as String] =
          financialRows(c['currencies'])
              .map(FinancialCurrencyTotals.new)
              .toList();
    }
    state.financialTotals.value = Map.unmodifiable(totals);
    if (merchant) {
      state.merchantContacts.value = List.unmodifiable(all.map((c) =>
          MerchantPendingContact(
              id: c['contact_id'] as String,
              merchantId: c['merchant_id'] as String,
              name: c['name'] as String,
              phone: c['phone'] as String? ?? '',
              createdAt: DateTime.parse(c['created_at'] as String))));
      final debts = <MerchantPendingDebt>[],
          payments = <MerchantPendingPayment>[];
      for (final row in sorted
          .where((r) => r['source'] == 'claim' && r['status'] == 'pending')) {
        final m = financialMovement(row, merchant: true, subject: subject);
        if (m.type == MovementType.debt) {
          debts.add(MerchantPendingDebt(
              id: row['id'] as String,
              merchantId: m.merchantId,
              contactId: m.customerId,
              amount: m.amount,
              currency: m.currency,
              createdAt: m.createdAt,
              description: m.description));
        } else {
          payments.add(MerchantPendingPayment(
              id: row['id'] as String,
              merchantId: m.merchantId,
              contactId: m.customerId,
              amount: m.amount,
              currency: m.currency,
              createdAt: m.createdAt,
              description: m.description));
        }
      }
      state.merchantPendingDebts.value = List.unmodifiable(debts);
      state.merchantPendingPayments.value = List.unmodifiable(payments);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _vault?.removeListener(_onVault);
    unawaited(_localSubscription?.cancel());
    super.dispose();
  }
}
