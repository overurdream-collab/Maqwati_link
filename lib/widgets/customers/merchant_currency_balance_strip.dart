import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../theme/app_colors.dart';
import '../finance_display.dart';

/// The signed, approved balance in each currency, not a sum of currencies.
/// A missing authoritative value is distinct from a confirmed zero balance.
class MerchantCurrencyBalanceStrip extends StatelessWidget {
  const MerchantCurrencyBalanceStrip({
    super.key,
    required this.balances,
    required this.keyPrefix,
    this.selected,
    this.onSelect,
  });

  final Map<CurrencyCode, Decimal> balances;
  final String keyPrefix;
  final CurrencyCode? selected;
  final ValueChanged<CurrencyCode>? onSelect;

  static String _label(CurrencyCode currency) => switch (currency) {
        CurrencyCode.yer => 'ريال يمني',
        CurrencyCode.sar => 'ريال سعودي',
        CurrencyCode.usd => 'دولار',
      };

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final currency in CurrencyCode.values) ...[
          if (currency != CurrencyCode.values.first) const SizedBox(width: 6),
          Expanded(
            child: Builder(
              builder: (context) {
                final balance = balances[currency];
                final value =
                    balance == null ? '—' : FinanceDisplay.amount(balance);
                final active = currency == selected;
                final border = BorderRadius.circular(11);
                final surface = Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 9,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _label(currency),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.text, fontSize: 11),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          value,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            color:
                                balance == null ? colors.muted : colors.petrol,
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
                return Semantics(
                  label: '${FinanceDisplay.currencyName(currency)}: '
                      '${balance == null ? 'الرصيد غير متاح' : value}',
                  selected: onSelect == null ? null : active,
                  child: Material(
                    color: active ? colors.pale : colors.card,
                    shape: RoundedRectangleBorder(
                      borderRadius: border,
                      side: BorderSide(
                        color: active ? colors.petrol : colors.cardBorder,
                        width: active ? 2 : 1,
                      ),
                    ),
                    child: onSelect == null
                        ? KeyedSubtree(
                            key: ValueKey('${keyPrefix}_${currency.name}'),
                            child: ExcludeSemantics(child: surface),
                          )
                        : InkWell(
                            key: ValueKey('${keyPrefix}_${currency.name}'),
                            borderRadius: border,
                            onTap: () => onSelect!(currency),
                            child: ExcludeSemantics(child: surface),
                          ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
