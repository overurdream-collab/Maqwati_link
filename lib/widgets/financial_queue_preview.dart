import 'dart:async';
import 'dart:convert';
import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'maqwati_navigation.dart';
import '../services/app_state.dart';
import '../services/financial_sync.dart';
import '../services/fin13_ledger_gateway.dart';
import '../services/fin15_amendment_gateway.dart';
import '../screens/fin15_amendments_screen.dart';
import '../theme/app_colors.dart';
import 'app_chrome.dart';
import 'finance_display.dart';

String _title(bool merchant, String bucket) => bucket == 'needs_action'
    ? 'بحاجة لإجراء'
    : merchant
        ? 'في انتظار موافقة العملاء'
        : 'في انتظار موافقة التجار';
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
  const FinancialQueuePreview({super.key, required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Map<String, dynamic>>(
          valueListenable: state.financialPreview,
          builder: (context, data, _) => Column(children: [
                for (final bucket in ['needs_action', 'waiting']) ...[
                  AppSectionTitle(
                      title:
                          '${_title(state.financialMerchant, bucket)} (${data['queue_counts']?[bucket] ?? 0})',
                      trailing: TextButton(
                          key: Key('financial_all_$bucket'),
                          onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                  builder: (_) => FinancialApprovalScreen(
                                      state: state, bucket: bucket))),
                          child: const Text('الاطلاع على الكل'))),
                  const SizedBox(height: 8),
                  AppSurface(
                      padding: const EdgeInsets.all(12),
                      child: _rows(
                          context,
                          financialRows(data[bucket]?['items'])
                              .take(5)
                              .toList(),
                          bucket)),
                  const SizedBox(height: 20)
                ]
              ]));
  Widget _rows(
      BuildContext context, List<Map<String, dynamic>> rows, String bucket) {
    if (rows.isEmpty)
      return const Padding(
          padding: EdgeInsets.all(12),
          child: Text('لا توجد طلبات معلقة في هذا القسم.'));
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final row in rows) {
      groups.putIfAbsent(row['contact_id'] as String, () => []).add(row);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final group in groups.values) ...[
        Text(
            '${state.financialMerchant ? group.first['contact_name'] : group.first['merchant_name']}',
            style: TextStyle(
                color: context.colors.petrol, fontWeight: FontWeight.bold)),
        for (final row in group)
          ListTile(
              key: ValueKey('preview_${row['source']}_${row['id']}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(_amount(row)),
              subtitle: Text(_reason(row)),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) =>
                      FinancialApprovalScreen(state: state, bucket: bucket)))),
      ]
    ]);
  }
}

class FinancialApprovalScreen extends StatefulWidget {
  const FinancialApprovalScreen(
      {super.key, required this.state, required this.bucket});
  final AppState state;
  final String bucket;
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
        'limit': '50',
        if (more && _cursor != null) 'cursor': _cursor!
      });
      if (!mounted) return;
      setState(() {
        if(!more)_rows.clear();
        for (final row in financialRows(data['items'])) {
          _rows[_key(row)] = row;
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
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text(accept ? 'الموافقة على الطلب' : 'رفض الطلب'),
                content: Text('${_amount(row)}\n${_reason(row)}'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('إلغاء')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('تأكيد'))
                ]));
    if (yes != true) return;
    setState(() => _busy = true);
    try {
      final gateway = widget.state.financialGateway!;
      if (row['source'] == 'relationship') {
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
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _load();
      }
    }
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
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Text(_error!, style: TextStyle(color: context.colors.danger)),
              for (final row in rows)
                Card(
                    key: ValueKey('approval_${row['source']}_${row['id']}'),
                    child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                  '${widget.state.financialMerchant ? row['contact_name'] : row['merchant_name']}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold)),
                              Text(_amount(row)),
                              Text(_reason(row)),
                              if (row['description'] != null)
                                Text(row['description'] as String),
                              if (row['payment_info'] != null)
                                TextButton(
                                    onPressed: () => _evidence(row),
                                    child: const Text('بيانات وإشعار التسديد')),
                              if (row['pending_reason'] == 'amendment')
                                OutlinedButton(
                                    onPressed: () => Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                            builder: (_) => Fin15AmendmentsScreen(
                                                gateway:
                                                    Fin15HttpAmendmentGateway(
                                                        widget.state
                                                            .financialGateway!),
                                                forMerchant: widget
                                                    .state.financialMerchant))),
                                    child: const Text('مراجعة طلب التعديل')),
                              if (widget.bucket == 'needs_action' &&
                                  row['pending_reason'] != 'amendment')
                                Wrap(spacing: 8, children: [
                                  FilledButton(
                                      onPressed: _busy
                                          ? null
                                          : () => _decide(row, true),
                                      child: const Text('موافقة')),
                                  OutlinedButton(
                                      onPressed: _busy
                                          ? null
                                          : () => _decide(row, false),
                                      child: const Text('رفض'))
                                ])
                            ]))),
              if (rows.isEmpty && !_busy)
                const Text('لا توجد طلبات في هذا القسم.'),
              if (_cursor != null)
                TextButton(
                    onPressed: _busy ? null : () => _load(more: true),
                    child: const Text('تحميل المزيد'))
            ])));
  }
}
