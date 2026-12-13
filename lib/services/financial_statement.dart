import 'package:decimal/decimal.dart';
import '../models/app_models.dart';
import '../widgets/customers/customer_statement_calculator.dart';
import 'fin08_api_client.dart';
import 'financial_sync.dart';

/// Paginated statement at one durable account version. Any intervening write
/// invalidates the export instead of silently mixing old and new balances.
class FinancialStatementReader {
  FinancialStatementReader(this.gateway,
      {required this.contactId,
      required this.subject,
      required this.merchant,
      required this.currency,
      required this.from,
      required this.to,
      this.filter});
  final Fin08HttpClaimsGateway gateway;
  final String contactId, subject, from, to;
  final bool merchant;
  final CurrencyCode currency;
  final MovementStatus? filter;
  Map<String, dynamic>? summary;
  final Map<String, MovementModel> _rows = {};
  String? cursor;
  bool complete = false;
  Future<void> load({bool more = false}) async {
    final data = await gateway.sendCycle('statement', query: {
      'contact_id': contactId,
      'currency': currency.name.toUpperCase(),
      'from': from,
      'to': to,
      'limit': '100',
      if (filter != null)
        'status':
            filter == MovementStatus.cancelled ? 'superseded' : filter!.name,
      if (more && cursor != null) 'cursor': cursor!,
      if (more && summary != null) 'version': summary!['version'] as String
    });
    if (!more) _rows.clear();
    summary = data;
    for (final row in financialRows(data['items'])) {
      final movement =
          financialMovement(row, merchant: merchant, subject: subject);
      _rows[movement.id] = movement;
    }
    cursor = data['next_cursor'] as String?;
    complete = cursor == null;
  }

  Future<void> loadAll() async {
    await load();
    while (!complete) await load(more: true);
  }

  CustomerStatement get statement {
    final data = summary!;
    final rows = _rows.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return CustomerStatement(
        customerId: contactId,
        currency: currency,
        from: DateTime.parse(from),
        to: DateTime.parse(to),
        filter: filter,
        openingBalance: Decimal.parse(data['opening_balance'] as String),
        approvedDebts: Decimal.parse(data['approved_debts'] as String),
        approvedPayments: Decimal.parse(data['approved_payments'] as String),
        pendingAmount: Decimal.parse(data['pending_debts'] as String) +
            Decimal.parse(data['pending_payments'] as String),
        closingBalance: Decimal.parse(data['closing_balance'] as String),
        rows: rows,
        allPeriodRows: rows,
        hasApprovedRelationship:
            data['contact']['relationship_status'] == 'approved',
        serverVerified: data['_offline'] != true,
        completeRows: complete);
  }
}
