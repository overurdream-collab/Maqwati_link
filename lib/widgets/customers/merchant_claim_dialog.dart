import 'dart:math';

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/fin08_api_client.dart';

/// Existing FIN08 creation flow, pinned to the selected merchant contact.
Future<Fin08ClaimReceipt?> showMerchantClaimDialog(
  BuildContext context, {
  required Fin08ClaimsGateway gateway,
  required Fin08MerchantContact contact,
  required MovementType type,
  CurrencyCode initialCurrency = CurrencyCode.yer,
}) async {
  var amountText = '';
  var descriptionText = '';
  CurrencyCode currency = initialCurrency;
  // Keep same key throughout retries of THIS request, including timeout.
  final random = Random.secure();
  final key = 'claim-' +
      List<int>.generate(20, (_) => random.nextInt(256))
          .map((n) => n.toRadixString(16).padLeft(2, '0'))
          .join();
  var saving = false;
  String? failure;
  return showDialog<Fin08ClaimReceipt>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => StatefulBuilder(
      builder: (ctx, setDialog) => AlertDialog(
        scrollable: true,
        title: Text(
            '${type == MovementType.payment ? 'تسجيل دفعة مستلمة' : 'دين معلق'} — ${contact.name}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(type == MovementType.payment
              ? 'للعميل المرتبط، تُعتمد الدفعة عند تأكيد الخادم دون موافقة إضافية. إذا لم يكتمل الارتباط، تُحفظ في سجل التاجر ولا تُحتسب في الرصيد المشترك.'
              : 'لا يُضاف الدين إلى الرصيد المعتمد قبل موافقة العميل والعلاقة أو سريان تفويضه للديون الجديدة.'),
          TextField(
              key: const Key('fin08_claim_amount'),
              onChanged: (v) => amountText = v,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'المبلغ')),
          DropdownButton<CurrencyCode>(
              value: currency,
              isExpanded: true,
              items: CurrencyCode.values
                  .map((c) => DropdownMenuItem(
                      value: c, child: Text(c.name.toUpperCase())))
                  .toList(),
              onChanged: saving
                  ? null
                  : (next) {
                      if (next != null) setDialog(() => currency = next);
                    }),
          TextField(
              key: const Key('fin08_claim_description'),
              onChanged: (v) => descriptionText = v,
              decoration: const InputDecoration(labelText: 'الوصف (اختياري)')),
          if (failure != null)
            Text(failure!,
                style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
        ]),
        actions: [
          TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('إلغاء')),
          FilledButton(
              key: const Key('fin08_save_claim'),
              onPressed: saving
                  ? null
                  : () async {
                      Decimal money;
                      try {
                        money = Decimal.parse(amountText.trim());
                        if (money <= Decimal.zero) {
                          throw const FormatException(
                              'positive amount required');
                        }
                      } catch (_) {
                        setDialog(() => failure = 'أدخل مبلغاً عشرياً صحيحاً.');
                        return;
                      }
                      setDialog(() {
                        saving = true;
                        failure = null;
                      });
                      var success = false;
                      try {
                        final receipt = await gateway.createMerchantClaim(
                            contactId: contact.id,
                            amount: money,
                            currency: currency,
                            type: type,
                            idempotencyKey: key,
                            description: descriptionText.trim().isEmpty
                                ? null
                                : descriptionText.trim());
                        if (!ctx.mounted) return;
                        success = true;
                        Navigator.pop(ctx, receipt);
                      } catch (e) {
                        if (ctx.mounted)
                          setDialog(() => failure = e is Fin08ApiError
                              ? e.message
                              : 'تعذر تأكيد حفظ العملية. حاول مرة أخرى من نفس النافذة.');
                      } finally {
                        if (!success && ctx.mounted)
                          setDialog(() => saving = false);
                      }
                    },
              child: Text(type == MovementType.payment
                  ? 'حفظ المبلغ المستلم'
                  : 'حفظ كدين معلق')),
        ],
      ),
    ),
  );
}
