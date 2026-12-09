import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../theme/app_colors.dart';
import '../app_chrome.dart';
import '../customers/merchant_currency_balance_strip.dart';
import '../finance_display.dart';

/// Presentation only. Each role supplies its own scoped financial projection.
class HomeCurrencyFigures {
  const HomeCurrencyFigures({
    required this.debt,
    required this.payment,
    required this.pending,
  });

  final Decimal debt;
  final Decimal payment;
  final Decimal pending;
  Decimal get balance => debt - payment;
}

class HomeCurrencySummary extends StatefulWidget {
  const HomeCurrencySummary({
    super.key,
    required this.title,
    required this.figures,
    this.showCollectionRate = false,
    this.unavailableMessage = 'الرصيد غير متاح',
  });

  final String title;
  final Map<CurrencyCode, HomeCurrencyFigures> figures;
  final bool showCollectionRate;
  final String unavailableMessage;

  @override
  State<HomeCurrencySummary> createState() => _HomeCurrencySummaryState();
}

class _HomeCurrencySummaryState extends State<HomeCurrencySummary> {
  CurrencyCode _selected = CurrencyCode.yer;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final current = widget.figures[_selected];
    String amount(Decimal? value) =>
        value == null ? '—' : FinanceDisplay.amount(value);
    final rate = current == null || current.debt <= Decimal.zero
        ? '—'
        : '${((current.payment / current.debt).toDouble().clamp(0.0, 1.0) * 100).round()}%';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          header: true,
          child: AppSectionTitle(title: widget.title),
        ),
        const SizedBox(height: 5),
        Text(
          'صافي الرصيد المعتمد لكل عملة',
          style: TextStyle(color: colors.muted, fontSize: 11),
        ),
        const SizedBox(height: 8),
        MerchantCurrencyBalanceStrip(
          key: const Key('home_currency_strip'),
          balances: widget.figures.map(
            (currency, figures) => MapEntry(currency, figures.balance),
          ),
          keyPrefix: 'home_currency',
          selected: _selected,
          onSelect: (currency) => setState(() => _selected = currency),
        ),
        const SizedBox(height: 8),
        if (current == null)
          Text(
            widget.unavailableMessage,
            style: TextStyle(color: colors.muted, fontSize: 11),
          )
        else
          Text.rich(
            TextSpan(
              text: '${FinanceDisplay.currencyName(_selected)}: ',
              children: [
                TextSpan(text: 'المسدد المعتمد ${amount(current.payment)}'),
                const TextSpan(text: ' · '),
                TextSpan(
                  text: 'المعلّق خارج الرصيد ${amount(current.pending)}',
                ),
                if (widget.showCollectionRate)
                  TextSpan(text: ' · نسبة التحصيل $rate'),
              ],
            ),
            key: const Key('home_currency_breakdown'),
            style: TextStyle(color: colors.muted, fontSize: 11, height: 1.5),
          ),
      ],
    );
  }
}
