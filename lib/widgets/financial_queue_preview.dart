import 'dart:async';
import 'dart:convert';
import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'maqwati_navigation.dart';
import '../models/app_models.dart';
import '../services/app_state.dart';
import '../services/fin08_api_client.dart';
import 'financial_decision_confirmation.dart';
import '../services/financial_sync.dart';
import '../services/fin13_ledger_gateway.dart';
import '../services/fin15_amendment_gateway.dart';
import '../screens/fin15_amendments_screen.dart';
import '../theme/app_colors.dart';
import 'home/home_queue_card.dart';
import 'finance_display.dart';

String _title(bool merchant, String bucket) => switch (bucket) {
  'needs_action' => 'تحتاج إلى مراجعتك',
  'relationships' => merchant ? 'طلبات ارتباط العملاء' : 'طلبات ارتباط التجار',
  _ => merchant ? 'في انتظار موافقة العملاء' : 'في انتظار موافقة التجار',
};
String _reason(Map<String, dynamic> row) => row['source'] == 'relationship'
    ? 'طلب ارتباط مستقل عن العمليات المالية'
    : switch (row['pending_reason']) {
        'upload' => 'محفوظ على الجهاز — بانتظار الإرسال للخادم',
        'local_review' => 'محفوظ على الجهاز — يحتاج مراجعة سبب رفض الإرسال',
        'registration' => 'العميل غير مسجل — ينتظر توثيق هويته',
        'relationship' => 'وافقت العملية وتنتظر استكمال الارتباط',
        'amendment' => 'طلب تعديل يحتاج مراجعة التاجر',
        'merchant_approval' => 'بانتظار موافقة التاجر',
        'customer_approval' => 'بانتظار موافقة العميل',
        _ => 'قيد المراجعة'
      };
String _amount(Map<String, dynamic> row) => row['source'] == 'relationship'
    ? 'طلب ارتباط'
    : '${row['type'] == 'payment' ? 'تسديد' : 'دين'} • ${FinanceDisplay.amount(Decimal.parse(row['amount'] as String))} ${row['currency']}';

class FinancialQueuePreview extends StatelessWidget {
  const FinancialQueuePreview({
    super.key, required this.state, this.onOpenLegacyClaims,
  });
  final AppState state;
  final VoidCallback? onOpenLegacyClaims;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Map<String, dynamic>>(
        valueListenable: state.financialPreview,
        builder: (context, data, _) {
          final grouped = data['home_queues'];
          final links = financialRows(grouped?['relationships']?['items']);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, bucket) in
                  const ['needs_action', 'waiting', 'relationships'].indexed) ...[
                if (index != 0) const SizedBox(height: 9),
                HomeQueueCard(
                  icon: switch (bucket) {
                    'needs_action' => Icons.fact_check_outlined,
                    'waiting' => Icons.hourglass_top_rounded,
                    _ => Icons.handshake_outlined,
                  },
                  title: _title(state.financialMerchant, bucket),
                  subtitle: _subtitle(data, bucket, links),
                  count: _count(data, bucket),
                  keyValue: 'financial_all_$bucket',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => FinancialApprovalScreen(
                        state: state,
                        bucket: bucket,
                        onOpenLegacyClaims: bucket == 'needs_action'
                            ? onOpenLegacyClaims
                            : null,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      );

  int? _count(Map<String, dynamic> data, String bucket) {
    if (data['home_queues'] == null) return null;
    final key = bucket == 'relationships' ? bucket : 'activity_$bucket';
    return int.tryParse('${data['queue_counts']?[key]}');
  }

  String _subtitle(Map<String, dynamic> data, String bucket,
      List<Map<String, dynamic>> links) {
    final count = _count(data, bucket);
    if (count == null) return 'افتح القائمة للاطلاع على الطلبات.';
    if (count == 0) return switch (bucket) {
      'needs_action' => 'لا توجد عمليات بانتظار مراجعتك.',
      'waiting' => 'لا توجد عمليات بانتظار الطرف الآخر.',
      _ => 'لا توجد طلبات ارتباط معلقة.',
    };
    if (bucket != 'relationships') {
      return bucket == 'needs_action'
          ? 'عمليات بانتظار قرارك.'
          : 'عمليات بانتظار الطرف الآخر.';
    }
    final names = links.map((row) =>
        row[state.financialMerchant ? 'contact_name' : 'merchant_name'])
        .whereType<String>().where((name) => name.trim().isNotEmpty).toSet();
    return names.isEmpty
        ? 'طلبات ارتباط معلقة.'
        : names.take(3).join('، ');
  }
}

class FinancialApprovalScreen extends StatefulWidget {
  const FinancialApprovalScreen(
      {super.key, required this.state, required this.bucket, this.onOpenLegacyClaims});
  final AppState state;
  final String bucket;
  final VoidCallback? onOpenLegacyClaims;
  @override
  State<FinancialApprovalScreen> createState() =>
      _FinancialApprovalScreenState();
}

class _FinancialApprovalScreenState extends State<FinancialApprovalScreen> {
  final Map<String, Map<String, dynamic>> _rows = {};
  String? _cursor, _error;
  bool _busy = false, _again = false;
  StreamSubscription<Map<String, dynamic>>? _events;
  String _key(Map<String, dynamic> row) => '${row['source']}:${row['id']}';
  @override
  void initState() {
    super.initState();
    _events = widget.state.financialGateway!.financialEvents.listen((data) {
      for (final row in financialRows(data['items'])) {
        if (row['status'] != 'pending') _rows.remove(_key(row));
      }
      for (final id in data['removed_contacts'] as List? ?? []) {
        _rows.removeWhere((_, r) => r['contact_id'] == id);
      }
      _load();
    });
    _load();
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    if (_busy) {
      _again = true;
      return;
    }
    setState(() => _busy = true);
    try {
      final data =
          await widget.state.financialGateway!.sendCycle('queue', query: {
        'bucket': widget.bucket,
        if (widget.bucket != 'relationships') 'kind': 'activities',
        'limit': '50',
        if (more && _cursor != null) 'cursor': _cursor!
      });
      if (!mounted) return;
      setState(() {
        if(!more)_rows.clear();
        for (final row in financialRows(data['items'])) {
          if ((row['source'] == 'relationship') ==
              (widget.bucket == 'relationships')) {
            _rows[_key(row)] = row;
          }
        }
        _cursor = data['next_cursor'] as String?;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_again) {
          _again = false;
          unawaited(_load());
        }
      }
    }
  }

  Future<void> _decide(Map<String, dynamic> row, bool accept) async {
    final reason = await showFinancialDecisionConfirmation(
      context,
      accept: accept,
      title: accept ? 'الموافقة على الطلب' : 'رفض الطلب',
      summary: '${_amount(row)}\n${_reason(row)}',
    );
    if (reason == null || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final gateway = widget.state.financialGateway!;
      if (!accept) {
        final id = Uri.encodeComponent(row['id'] as String);
        final source = row['source'];
        final path = switch (source) {
          'relationship' => 'relationships/$id/decision',
          'claim' => 'v1/customer/previous-claims/$id/decision',
          _ => 'v1/relationships/${Uri.encodeComponent(row['relationship_id'] as String)}/operations/$id/decision',
        };
        final body = {'decision': 'reject', 'reason': reason};
        final result = source == 'relationship'
            ? await gateway.sendCycleAction(path, body)
            : await gateway.sendFinancial('POST', path, body: body);
        final resultKey = source == 'claim' ? 'claim_id' :
            source == 'relationship' ? 'relationship_id' : 'operation_id';
        if (result[resultKey] != row['id'] ||
            (source == 'claim' ? result['decision'] != 'reject' : result['status'] != 'rejected') ||
            result['rejection_reason_recorded'] != true) {
          throw const Fin08ApiError('لم يؤكّد الخادم حفظ سبب الرفض؛ حدّث القائمة قبل إعادة المحاولة.');
        }
      } else if (row['source'] == 'relationship') {
        await gateway.sendCycleAction('relationships/${row['id']}/decision',
            {'decision': accept ? 'accept' : 'reject'});
      } else if (row['source'] == 'claim') {
        await gateway.decidePreviousClaim(row['id'] as String, accept: accept);
      } else {
        await Fin13HttpLedgerGateway(gateway).decide(
            row['relationship_id'] as String, row['id'] as String,
            accept: accept);
      }
      if (mounted) setState(() => _rows.remove(_key(row)));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          e is Fin08ApiError ? e.message : 'لم نؤكّد حفظ القرار.',
        )));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _load();
      }
    }
  }

  CurrencyCode? _proposalCurrency(Map<String, dynamic> row) {
    if (widget.state.financialMerchant || widget.bucket != 'needs_action' ||
        row['type'] != 'debt' || row['pending_reason'] != 'customer_approval' ||
        (row['source'] != 'claim' && row['source'] != 'operation') ||
        (row['source'] == 'operation' && row['relationship_id'] is! String)) {
      return null;
    }
    return switch (row['currency']) {
      'YER' => CurrencyCode.yer, 'SAR' => CurrencyCode.sar,
      'USD' => CurrencyCode.usd, _ => null,
    };
  }

  Future<void> _propose(Map<String, dynamic> row, CurrencyCode currency) async {
    final isClaim = row['source'] == 'claim';
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => Fin15AmountProposalDialog(
        gateway: Fin15HttpAmendmentGateway(widget.state.financialGateway!),
        originalAmount: Decimal.parse(row['amount'] as String),
        currency: currency,
        claimId: isClaim ? row['id'] as String : null,
        relationshipId: isClaim ? null : row['relationship_id'] as String,
        operationId: isClaim ? null : row['id'] as String,
      ),
    );
    if (mounted && saved == true) await _load();
  }

  Widget _details(Map<String, dynamic> row, List<Widget> actions) {
    final c = context.colors;
    final theme = Theme.of(context).textTheme;
    final value = row[widget.state.financialMerchant ? 'contact_name' : 'merchant_name'];
    final name = value is String && value.trim().isNotEmpty
        ? value : 'الاسم غير متاح';
    final rawDate = row['created_at'];
    final date = rawDate is String ? DateTime.tryParse(rawDate) : null;
    final description = row['description'];
    final link = row['source'] == 'relationship';
    return Card(
      key: ValueKey('approval_${row['source']}_${row['id']}'),
      margin: const EdgeInsets.only(bottom: 9),
      color: c.card,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(color: c.cardBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(name, style: theme.titleMedium?.copyWith(
              color: c.text, fontWeight: FontWeight.w900,
            )),
            if (date != null)
              Text(
                'تاريخ الطلب: ${MaterialLocalizations.of(context).formatMediumDate(date.toUtc().add(const Duration(hours: 3)))}',
                style: theme.bodySmall?.copyWith(color: c.muted),
              ),
            const SizedBox(height: 7),
            Text(_amount(row), style: theme.bodyLarge?.copyWith(
              color: c.text, fontWeight: FontWeight.w800,
            )),
            const SizedBox(height: 4),
            Text(
              link && row['next_actor'] != (widget.state.financialMerchant ? 'merchant' : 'customer')
                  ? 'بانتظار موافقة الطرف الآخر'
                  : link ? 'بانتظار قرارك' : _reason(row),
              style: theme.bodySmall?.copyWith(color: c.muted),
            ),
            if (description is String && description.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(description, style: theme.bodyMedium),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 6, children: actions),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _evidence(Map<String, dynamic> row) async {
    try {
      final data = await widget.state.financialGateway!.sendFinancial('GET',
          'v1/relationships/${row['relationship_id']}/operations/${row['id']}/evidence');
      if (mounted)
        await showDialog<void>(
            context: context,
            builder: (_) => Dialog(
                    child: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                  SelectableText(
                      'الطريقة: ${data['method'] ?? 'غير محددة'}\nالمحفظة: ${data['wallet'] ?? 'غير محددة'}\nالمرجع: ${data['reference'] ?? 'غير مرفق'}'),
                  if (data['receipt_base64'] != null)
                    Image.memory(base64Decode(data['receipt_base64'] as String),cacheWidth:1200)
                ]))));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows.values.toList()
      ..sort((a, b) => DateTime.parse(b['created_at'] as String)
          .compareTo(DateTime.parse(a['created_at'] as String)));
    return Scaffold(
        appBar: MaqwatiAppBar(
            title: Text(_title(widget.state.financialMerchant, widget.bucket))),
        body: RefreshIndicator(
            onRefresh: () => _load(),
            child: ListView(padding: const EdgeInsets.all(16), children: [
              if (widget.onOpenLegacyClaims != null)
                OutlinedButton(
                  onPressed: widget.onOpenLegacyClaims,
                  child: const Text('المطالبات والتعديلات والمراجعة الجماعية'),
                ),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Text(_error!, style: TextStyle(color: context.colors.danger)),
              for (final row in rows)
                _details(row, [
                  if (row['payment_info'] != null)
                    TextButton(
                      onPressed: () => _evidence(row),
                      child: const Text('بيانات وإشعار التسديد'),
                    ),
                  if (row['pending_reason'] == 'amendment')
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => Fin15AmendmentsScreen(
                            gateway: Fin15HttpAmendmentGateway(widget.state.financialGateway!),
                            forMerchant: widget.state.financialMerchant,
                          ),
                        ),
                      ),
                      child: const Text('مراجعة طلب التعديل'),
                    ),
                  if ((widget.bucket == 'needs_action' && row['pending_reason'] != 'amendment') ||
                      (widget.bucket == 'relationships' &&
                        row['next_actor'] == (widget.state.financialMerchant ? 'merchant' : 'customer'))) ...[
                    FilledButton(
                      onPressed: _busy ? null : () => _decide(row, true),
                      child: const Text('موافقة'),
                    ),
                    if (_proposalCurrency(row) case final currency?)
                      OutlinedButton(
                        onPressed: _busy ? null : () => _propose(row, currency),
                        child: const Text('طلب تعديل'),
                      ),
                    OutlinedButton(
                      onPressed: _busy ? null : () => _decide(row, false),
                      child: const Text('رفض'),
                    ),
                  ],
                ]),
              if (rows.isEmpty && !_busy)
                const Text('لا توجد طلبات في هذا القسم.'),
              if (_cursor != null)
                TextButton(
                    onPressed: _busy ? null : () => _load(more: true),
                    child: const Text('تحميل المزيد'))
            ])));
  }
}
