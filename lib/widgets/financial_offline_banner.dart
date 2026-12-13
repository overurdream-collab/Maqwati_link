import 'package:flutter/material.dart';
import '../services/app_state.dart';

class FinancialOfflineBanner extends StatelessWidget {
  const FinancialOfflineBanner({super.key, required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<
          Map<String, dynamic>>(
      valueListenable: state.financialPreview,
      builder: (context, data, _) {
        if (state.financialGateway == null) return const SizedBox.shrink();
        final pending = data['local_pending'] as int? ?? 0,
            review = data['local_review'] as List? ?? [];
        final warnings = data['credit_warnings'] as List? ?? [];
        final connected = data['connected'] == true;
        if (connected && pending == 0 && warnings.isEmpty)
          return const SizedBox.shrink();
        return Material(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Column(children: [
                  Text(
                      data['_unknown_balances'] == true
                          ? 'الأرصدة غير متاحة على هذا الجهاز حتى أول مزامنة. يمكنك تسجيل القيود محليًا.'
                          : connected
                              ? 'المزامنة متصلة'
                              : 'وضع دون اتصال — الأرصدة من آخر مزامنة محفوظة',
                      key: const Key('financial_connection_status')),
                  if (pending > 0)
                    Text(
                        '$pending قيد محفوظ على الجهاز بانتظار المزامنة أو المراجعة. لا يؤثر على الرصيد قبل اعتماد الخادم.',
                        key: const Key('financial_local_pending')),
                  for (final warning in warnings)
                    Row(children: [
                      Expanded(
                          child: Text(
                              'تنبيه ائتماني: الرصيد المتوقع ${warning['projected_balance']} ${warning['currency']} يتجاوز الحد ${warning['limit_amount']}.')),
                      TextButton(
                          onPressed: () async {
                            final vault = await state.financialGateway!.vault!;
                            await vault
                                .dismissCreditWarning(warning['id'] as String);
                          },
                          child: const Text('إغلاق التنبيه'))
                    ]),
                  if (review.isNotEmpty)
                    TextButton(
                        onPressed: () => showDialog<void>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                                    title: const Text('قيود تحتاج مراجعة'),
                                    content: SizedBox(
                                        width: 400,
                                        child: ListView(
                                            shrinkWrap: true,
                                            children: [
                                              for (final row in review)
                                                ListTile(
                                                    title: Text(row['error']
                                                            as String? ??
                                                        'لم يقبل الخادم القيد'),
                                                    subtitle: Text(
                                                        '${row['body']['amount'] ?? ''} ${row['body']['currency'] ?? ''}'),
                                                    trailing: TextButton(
                                                        onPressed: () async {
                                                          final vault = await state
                                                              .financialGateway!
                                                              .vault!;
                                                          await vault.retry(
                                                              row['key']
                                                                  as String);
                                                          if (ctx.mounted)
                                                            Navigator.pop(ctx);
                                                        },
                                                        child: const Text(
                                                            'إعادة المحاولة')))
                                            ])),
                                    actions: [
                                      TextButton(
                                          onPressed: () => Navigator.pop(ctx),
                                          child: const Text('إغلاق'))
                                    ])),
                        child: const Text('عرض أسباب المراجعة'))
                ])));
      });
}
