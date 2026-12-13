import 'package:decimal/decimal.dart';

import '../models/app_models.dart';
import 'fin08_api_client.dart';

String movementReportDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// All report rows are obtained from the live scoped ledger, not UI pages.
class MovementReport {
  const MovementReport({
    required this.from,
    required this.to,
    required this.currencies,
    required this.rows,
    required this.merchant,
  });

  static const maxRows = 1200;
  final DateTime from, to;
  final List<CurrencyCode> currencies;
  final List<MovementReportRow> rows;
  final bool merchant;

  static Future<MovementReport> load(
    Fin08HttpClaimsGateway gateway, {
    required DateTime from,
    required DateTime to,
    required CurrencyCode? currency,
    required bool merchant,
  }) async {
    String? cursor, version;
    final cursors = <String>{};
    final seen = <(String, String)>{};
    final rows = <MovementReportRow>[];
    do {
      final page = await gateway.sendCycle(
        'records',
        query: {
          'report': '1',
          'from': movementReportDate(from),
          'to': movementReportDate(to),
          'limit': '100',
          if (currency != null) 'currency': currency.name.toUpperCase(),
          if (cursor != null) 'cursor': cursor,
          if (version != null) 'report_version': version,
        },
      );
      final received = page['report_version'];
      if (page['_offline'] == true || received is! String) {
        throw const Fin08ApiError(
          'يتطلب تصدير التقرير اتصالًا مباشرًا بخادم يدعم التقارير.',
          code: 'report_unavailable',
        );
      }
      if (version != null && received != version) {
        throw const Fin08ApiError(
          'تغيرت الحركات أثناء استخراج التقرير؛ أعد التصدير.',
          code: 'statement_changed',
        );
      }
      version = received;
      final items = page['items'] as List<dynamic>;
      if (rows.length + items.length > maxRows) {
        throw const Fin08ApiError(
          'الفترة تضم أكثر من ١٢٠٠ حركة. اختر فترة أقصر للتصدير الكامل.',
          code: 'report_limit',
        );
      }
      for (final raw in items) {
        final row = Map<String, dynamic>.from(raw as Map);
        final parsed = MovementReportRow.parse(row, merchant: merchant);
        final day = movementReportDate(parsed.recordedAt);
        if (!seen.add((row['source'] as String, parsed.reference)) ||
            day.compareTo(movementReportDate(from)) < 0 ||
            day.compareTo(movementReportDate(to)) > 0 ||
            (currency != null && parsed.currency != currency)) {
          throw const FormatException('Inconsistent movement report row');
        }
        rows.add(parsed);
      }
      cursor = page['next_cursor'] as String?;
      if (cursor != null && (!cursors.add(cursor) || items.isEmpty)) {
        throw const FormatException('Inconsistent movement report cursor');
      }
    } while (cursor != null);
    return MovementReport(
      from: from,
      to: to,
      merchant: merchant,
      currencies: currency == null ? CurrencyCode.values : [currency],
      rows: List.unmodifiable(rows),
    );
  }
}

class MovementReportRow {
  const MovementReportRow({
    required this.recordedAt,
    required this.party,
    required this.reference,
    required this.details,
    required this.currency,
    required this.amount,
    required this.type,
    required this.status,
  });

  factory MovementReportRow.parse(
    Map<String, dynamic> row, {
    required bool merchant,
  }) {
    final currency = CurrencyCode.values.byName(
      (row['currency'] as String).toLowerCase(),
    );
    final type = MovementType.values.byName(row['type'] as String);
    final statusName = row['status'] as String;
    final status = statusName == 'superseded'
        ? MovementStatus.cancelled
        : MovementStatus.values.byName(statusName);
    return MovementReportRow(
      recordedAt: DateTime.parse(row['occurred_at'] as String)
          .toUtc()
          .add(const Duration(hours: 3)),
      party: row[merchant ? 'contact_name' : 'merchant_name'] as String? ?? '—',
      reference: row['id'] as String,
      details: row['description'] as String? ?? '',
      currency: currency,
      amount: Decimal.parse(row['amount'] as String),
      type: type,
      status: status,
    );
  }

  final DateTime recordedAt;
  final String party, reference, details;
  final CurrencyCode currency;
  final Decimal amount;
  final MovementType type;
  final MovementStatus status;
}
