import 'package:decimal/decimal.dart';
import 'app_models.dart';

/// All values belong to one currency; there is deliberately no mixed total.
class FinancialCurrencyTotals {
  FinancialCurrencyTotals(Map<String, dynamic> value)
      : currency = switch (value['currency']) {
          'YER' => CurrencyCode.yer,
          'SAR' => CurrencyCode.sar,
          'USD' => CurrencyCode.usd,
          _ => throw const FormatException('Invalid financial currency')
        },
        approvedDebts = Decimal.parse(value['approved_debts'] as String),
        approvedPayments = Decimal.parse(value['approved_payments'] as String),
        pendingDebts = Decimal.parse(value['pending_debts'] as String),
        pendingPayments = Decimal.parse(value['pending_payments'] as String),
        rejectedDebts = Decimal.parse(value['rejected_debts'] as String),
        rejectedPayments = Decimal.parse(value['rejected_payments'] as String),
        pendingCount = int.parse(value['pending_count'] as String),
        rejectedCount = int.parse(value['rejected_count'] as String);
  final CurrencyCode currency;
  final int pendingCount, rejectedCount;
  final Decimal approvedDebts,
      approvedPayments,
      pendingDebts,
      pendingPayments,
      rejectedDebts,
      rejectedPayments;
  Decimal get balance => approvedDebts - approvedPayments;
}
