import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../models/app_models.dart';
import '../models/financial_totals.dart';
import '../widgets/movement/movement_view_model.dart';
import 'app_state.dart';
import 'fin08_api_client.dart';
import 'financial_sync.dart';

/// A screen owns its filtered pages. It never replaces the shared account
/// snapshot, and changing one filter cannot reuse a cursor from another filter.
class FinancialRecordsPager extends ChangeNotifier {
  FinancialRecordsPager(this.state) {
    _events = state.financialGateway!.financialEvents.listen((data) {
      final indexed = {for (final row in rows) row.id: row};
      for (final raw in financialRows(data['items'])) {
        final row = financialMovement(raw,
            merchant: state.financialMerchant,
            subject: state.financialSubject!);
        if (_matches(row))
          indexed[row.id] = row;
        else
          indexed.remove(row.id);
      }
      for (final id in data['removed_contacts'] as List? ?? [])
        indexed.removeWhere((_, row) => row.customerId == id);
      rows = indexed.values.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      notifyListeners();
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 350),
          () => unawaited(load(preserve: data['reset'] != true)));
    });
  }
  final AppState state;
  StreamSubscription<Map<String, dynamic>>? _events;
  Timer? _debounce;
  Map<String, String> _query = {};
  String? _key, cursor;
  int _generation = 0;
  bool busy = false, _closed = false, hasLoaded = false, offlinePartial = false;
  Object? error;
  List<MovementModel> rows = [];
  Map<CurrencyCode, MovementPeriodTotals> totals =
      MovementQuery.totalsByCurrency(const []);
  final Map<String, CustomerModel> customers = {};
  final Map<String, String> merchantNames = {};
  void filters(Map<String, String> query) {
    final key = jsonEncode(query);
    if (key == _key) return;
    _key = key;
    _query = Map.of(query);
    _generation++;
    hasLoaded = false;
    _debounce?.cancel();
    _debounce =
        Timer(const Duration(milliseconds: 250), () => unawaited(load()));
  }

  Future<void> load({bool more = false, bool preserve = false}) async {
    if (_closed) return;
    final generation = ++_generation, query = Map<String, String>.from(_query);
    busy = true;
    error = null;
    notifyListeners();
    try {
      final data = await state.financialGateway!.sendCycle('records', query: {
        ...query,
        'limit': '50',
        'totals': '1',
        if (more && cursor != null) 'cursor': cursor!
      });
      if (_closed || generation != _generation) return;
      final retainedCursor = cursor;
      final keepCursor = preserve && rows.length > 50;
      final next = <String, MovementModel>{
        if (more || preserve)
          for (final row in rows)
            if (_matches(row)) row.id: row
      };
      for (final row in financialRows(data['items'])) {
        final movement = financialMovement(row,
            merchant: state.financialMerchant,
            subject: state.financialSubject!);
        next[movement.id] = movement;
        merchantNames[movement.merchantId] =
            row['merchant_name'] as String? ?? 'التاجر';
        if (state.financialMerchant)
          customers[movement.customerId] = CustomerModel(
              id: movement.customerId,
              name: row['contact_name'] as String? ?? 'العميل',
              phone: row['contact_phone'] as String? ?? '',
              primaryCurrency: CurrencyCode.yer,
              createdAt: movement.createdAt,
              updatedAt: movement.createdAt);
      }
      rows = next.values.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      cursor = keepCursor ? retainedCursor : data['next_cursor'] as String?;
      hasLoaded = true;
      offlinePartial = false;
      totals = {
        for (final raw in financialRows(data['currencies']))
          FinancialCurrencyTotals(raw).currency: _totals(raw)
      };
    } catch (e) {
      if (!_closed && generation == _generation) {
        error = e;
        if (e is Fin08ApiError && ['network', 'timeout'].contains(e.code)) {
          offlinePartial = true;
          if (rows.isEmpty)
            rows = state.movements.value.where(_matches).toList();
        }
      }
    } finally {
      if (!_closed && generation == _generation) {
        busy = false;
        notifyListeners();
      }
    }
  }

  List<MovementModel> get visibleRows {
    final indexed = {for (final row in rows) row.id: row};
    for (final row in state.movements.value) {
      if (row.localState != null || indexed.containsKey(row.id))
        indexed[row.id] = row;
    }
    return indexed.values.where(_matches).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  bool _matches(MovementModel row) {
    final q = _query;
    if (q['currency'] != null &&
        row.currency.name.toUpperCase() != q['currency']) return false;
    if (q['status'] != null &&
        (row.status == MovementStatus.cancelled
                ? 'superseded'
                : row.status.name) !=
            q['status']) return false;
    if (q['type'] != null && row.type.name != q['type']) return false;
    final at = row.createdAt.toUtc().add(const Duration(hours: 3));
    final day =
        '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
    if (q['from'] != null && day.compareTo(q['from']!) < 0) return false;
    if (q['to'] != null && day.compareTo(q['to']!) > 0) return false;
    final search = q['search']?.toLowerCase();
    if (search != null) {
      final c = customers[row.customerId] ??
          state.customers.value
              .where((c) => c.id == row.customerId)
              .firstOrNull;
      if (!'${row.description ?? ''} ${row.amount} ${c?.name ?? ''} ${c?.phone ?? ''} ${merchantNames[row.merchantId] ?? ''}'
          .toLowerCase()
          .contains(search)) return false;
    }
    return true;
  }

  MovementPeriodTotals _totals(Map<String, dynamic> row) {
    final t = FinancialCurrencyTotals(row);
    return MovementPeriodTotals(
        grossNonRejected: t.approvedDebts +
            t.approvedPayments +
            t.pendingDebts +
            t.pendingPayments,
        approvedDebts: t.approvedDebts,
        approvedPayments: t.approvedPayments,
        pending: t.pendingDebts + t.pendingPayments,
        includedCount:
            int.parse(row['approved_count'] as String) + t.pendingCount);
  }

  @override
  void dispose() {
    _closed = true;
    _generation++;
    _debounce?.cancel();
    unawaited(_events?.cancel());
    super.dispose();
  }
}
