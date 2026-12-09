import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../theme/app_colors.dart';
import '../../theme/premium_tokens.dart';
import '../app_chrome.dart';
import '../finance_display.dart';
import 'home_feature_frame.dart';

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
  final PageController _pages = PageController();
  int _active = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  String _shortName(CurrencyCode currency) => switch (currency) {
    CurrencyCode.yer => 'ريال يمني',
    CurrencyCode.sar => 'ريال سعودي',
    CurrencyCode.usd => 'دولار',
  };

  Widget _balanceCard(BuildContext context, CurrencyCode currency) {
    final balance = widget.figures[currency]?.balance;
    final value = balance == null ? '—' : FinanceDisplay.amount(balance);
    final palette = context.premium;
    return Semantics(
      key: ValueKey('home_currency_${currency.name}'),
      container: true,
      label:
          '${FinanceDisplay.currencyName(currency)}: '
          '${balance == null ? 'الرصيد غير متاح' : value}',
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: palette.forWhiteText(palette.hero),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.account_balance_wallet_outlined,
                      size: 25,
                      color: Colors.white,
                    ),
                    const SizedBox(height: 9),
                    Text(
                      FinanceDisplay.currencyName(currency),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      value,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 34,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final selected = CurrencyCode.values[_active];
    final current = widget.figures[selected];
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
        HomeFeatureFrame(
          child: PageView.builder(
            key: const Key('home_currency_carousel'),
            controller: _pages,
            itemCount: CurrencyCode.values.length,
            onPageChanged: (index) => setState(() => _active = index),
            itemBuilder: (context, index) =>
                _balanceCard(context, CurrencyCode.values[index]),
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 4,
          children: [
            for (final (index, currency) in CurrencyCode.values.indexed)
              Semantics(
                selected: _active == index,
                child: TextButton(
                  key: ValueKey('home_currency_select_${currency.name}'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: _active == index
                        ? colors.petrol
                        : colors.muted,
                    backgroundColor: _active == index ? colors.pale : null,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                  ),
                  onPressed: () => _pages.jumpToPage(index),
                  child: Text(
                    _shortName(currency),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: _active == index
                          ? FontWeight.w800
                          : FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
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
              text: '${FinanceDisplay.currencyName(selected)}: ',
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
