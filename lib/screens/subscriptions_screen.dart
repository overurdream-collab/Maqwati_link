import 'dart:convert';
import 'package:flutter/material.dart';
import '../widgets/maqwati_navigation.dart';
import 'package:image_picker/image_picker.dart';
import '../services/fin08_api_client.dart';

/// One verified journey for both account types. Prices and role come from the server.
class SubscriptionsScreen extends StatefulWidget {
  const SubscriptionsScreen({super.key, required this.gateway});
  final Fin08HttpClaimsGateway gateway;
  @override
  State<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends State<SubscriptionsScreen> {
  Map<String, dynamic>? _catalog, _mine;
  String? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final results = await Future.wait([
        widget.gateway.sendSubscription('GET', 'catalog'),
        widget.gateway.sendSubscription('GET', 'mine')
      ]);
      if (mounted)
        setState(() {
          _catalog = results[0];
          _mine = results[1];
          _error = null;
        });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Map<String, dynamic>> _items(Map<String, dynamic>? value, String key) =>
      (value?[key] as List? ?? [])
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
  static const _statuses = {
    'new': 'جديد — أرفق إثبات الدفع',
    'reviewing': 'قيد المراجعة',
    'verifying': 'التحقق من الإيداع',
    'clarification': 'يحتاج إلى توضيح',
    'active': 'معتمد ومفعّل',
    'rejected': 'مرفوض',
    'cancelled': 'ملغي'
  };
  String _date(dynamic value) => value?.toString().split('T').first ?? '—';
  Future<void> _create(Map<String, dynamic> plan) async {
    final accounts = _items(_catalog, 'payment_accounts');
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('لم تضبط الإدارة حسابات الاستلام بعد.')));
      return;
    }
    var account = accounts.first['id'] as String, kind = 'new';
    final choice = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                  title: Text('طلب ${plan['name']}'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(
                        '${plan['price']} ${plan['currency']} • ${plan['duration_days']} يومًا'),
                    const Text(
                        'يُثبت السعر والمدة والعملة عند إنشاء الطلب. لا يبدأ التفعيل بمجرد رفع الإيصال.'),
                    DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: account,
                        decoration:
                            const InputDecoration(labelText: 'حساب الاستلام'),
                        items: accounts
                            .map((a) => DropdownMenuItem(
                                value: a['id'] as String,
                                child: Text(a['label'] as String)))
                            .toList(),
                        onChanged: (v) => update(() => account = v!)),
                    DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: kind,
                        decoration:
                            const InputDecoration(labelText: 'نوع الطلب'),
                        items: const [
                          DropdownMenuItem(
                              value: 'new', child: Text('اشتراك جديد')),
                          DropdownMenuItem(
                              value: 'renewal', child: Text('تجديد')),
                          DropdownMenuItem(
                              value: 'upgrade', child: Text('ترقية'))
                        ],
                        onChanged: (v) => update(() => kind = v!)),
                    Text(
                        '${accounts.firstWhere((a) => a['id'] == account)['provider']} • ${accounts.firstWhere((a) => a['id'] == account)['recipient']}'),
                    Text(accounts.firstWhere(
                                (a) => a['id'] == account)['instructions']
                            as String? ??
                        ''),
                  ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('رجوع')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('إنشاء طلب الاشتراك'))
                  ],
                )));
    if (choice != true || !mounted) return;
    setState(() => _busy = true);
    final key = 'subscription-${DateTime.now().microsecondsSinceEpoch}';
    try {
      await widget.gateway.sendSubscription('POST', 'requests',
          body: {
            'plan_id': plan['id'],
            'payment_account_id': account,
            'kind': kind
          },
          idempotencyKey: key);
      await _load();
    } catch (e) {
      if (mounted)
        setState(() => _error = '$e تحقق من قائمة طلباتك قبل إعادة الإنشاء.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _proof(Map<String, dynamic> row) async {
    final reference =
        TextEditingController(text: row['reference'] as String? ?? '');
    final depositDate = TextEditingController(
        text: row['deposit_date']?.toString().split('T').first ?? '');
    final message = TextEditingController();
    XFile? image;
    final form = GlobalKey<FormState>();
    final send = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                  title: const Text('إثبات الدفع'),
                  content: SingleChildScrollView(
                      child: Form(
                          key: form,
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            Text(
                                '${row['plan_snapshot']['name']} • ${row['plan_snapshot']['price']} ${row['plan_snapshot']['currency']}'),
                            Text(row['payment_account_snapshot']['instructions']
                                    as String? ??
                                ''),
                            TextFormField(
                                controller: reference,
                                maxLength: 160,
                                decoration: const InputDecoration(
                                    labelText:
                                        'رقم المرجع — اختياري عند عدم توفره')),
                            TextFormField(
                                controller: depositDate,
                                readOnly: true,
                                decoration: const InputDecoration(
                                    labelText: 'تاريخ الإيداع'),
                                validator: (v) => v?.isNotEmpty == true
                                    ? null
                                    : 'اختر تاريخ الإيداع',
                                onTap: () async {
                                  final value = await showDatePicker(
                                      context: context,
                                      firstDate: DateTime(2000),
                                      lastDate: DateTime.now(),
                                      initialDate: DateTime.now());
                                  if (value != null)
                                    update(() => depositDate.text =
                                        '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}');
                                }),
                            TextFormField(
                                controller: message,
                                maxLength: 500,
                                decoration: const InputDecoration(
                                    labelText: 'توضيح إضافي — اختياري')),
                            OutlinedButton.icon(
                                onPressed: () async {
                                  final selected = await ImagePicker()
                                      .pickImage(source: ImageSource.gallery);
                                  if (selected != null)
                                    update(() => image = selected);
                                },
                                icon: const Icon(Icons.receipt_long),
                                label: Text(image == null
                                    ? 'اختيار صورة الإيصال'
                                    : 'تم اختيار صورة')),
                            const Text(
                                'الإيصال للمراجعة فقط. تتحقق الإدارة من وصول المبلغ قبل التفعيل، ويجوز إرسال الطلب بلا رقم مرجع للتحقق اليدوي.'),
                          ]))),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('رجوع')),
                    FilledButton(
                        onPressed: () {
                          if (form.currentState!.validate() && image != null)
                            Navigator.pop(context, true);
                        },
                        child: const Text('إرسال للمراجعة'))
                  ],
                )));
    final ref = reference.text, date = depositDate.text, note = message.text;
    reference.dispose();
    depositDate.dispose();
    message.dispose();
    if (send != true || image == null || !mounted) return;
    setState(() => _busy = true);
    try {
      if (await image!.length() > 5000000)
        throw const FormatException('صورة الإيصال لا تتجاوز 5 ميجابايت.');
      final bytes = await image!.readAsBytes();
      final mime = bytes.length >= 12 && bytes[0] == 137
          ? 'image/png'
          : bytes.length >= 12 && bytes[0] == 255
              ? 'image/jpeg'
              : 'image/webp';
      await widget.gateway
          .sendSubscription('POST', 'requests/${row['id']}/proof', body: {
        'version': row['version'],
        'reference': ref,
        'deposit_date': date,
        'receipt_mime': mime,
        'receipt_base64': base64Encode(bytes),
        'message': note
      });
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plans = _items(_catalog, 'items'),
        requests = _items(_mine, 'requests'),
        periods = _items(_mine, 'periods');
    final labels =
        Map<String, dynamic>.from(_catalog?['limit_labels'] as Map? ?? {});
    return Scaffold(
        appBar: MaqwatiAppBar(title: const Text('باقتي واشتراكاتي'), actions: [
          IconButton(
              onPressed: _busy ? null : _load,
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث')
        ]),
        body: RefreshIndicator(
            onRefresh: _load,
            child: ListView(padding: const EdgeInsets.all(16), children: [
              if (_busy) const LinearProgressIndicator(),
              if (_mine?['trial']?['eligible'] == true)
                FilledButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            try {
                              await widget.gateway
                                  .sendSubscription('POST', 'trial', body: {});
                              await _load();
                            } catch (e) {
                              if (mounted)
                                setState(() => _error = e.toString());
                            }
                          },
                    child: const Text('بدء الفترة التجريبية')),
              if (_mine?['trial']?['remaining_seconds'] is int &&
                  (_mine!['trial']['remaining_seconds'] as int) > 0)
                Text(
                    'المتبقي من التجربة: ${Duration(seconds: _mine!['trial']['remaining_seconds'] as int).inHours} ساعة'),
              if (_mine?['trial']?['ending_soon'] == true)
                const Text(
                    'تنبيه: تقترب نهاية التجربة. اختر الباقة المناسبة من القائمة.'),
              if (_error != null)
                Card(
                    child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(_error!))),
              const Text('الإشعارات والمتابعة',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              ..._items(_mine, 'notifications').map((n) => ListTile(
                  leading: const Icon(Icons.notifications_active_outlined),
                  title: Text(n['message'] as String))),
              const Text('الباقات المتاحة',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
              if (_catalog != null && plans.isEmpty)
                const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('لم تنشر الإدارة باقات مناسبة لحسابك بعد.')),
              ...plans.map((plan) => Card(
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(plan['name'] as String,
                                style: const TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.bold)),
                            Text(
                                '${plan['price']} ${plan['currency']} • ${plan['duration_days']} يومًا'),
                            ...Map<String, dynamic>.from(
                                    plan['limits'] as Map? ?? {})
                                .entries
                                .map((e) => Text(
                                    '${labels[e.key] ?? e.key}: ${e.value ?? 'غير محدود'}')),
                            FilledButton(
                                onPressed: _busy ? null : () => _create(plan),
                                child: const Text('اشتراك الآن')),
                          ])))),
              const Text('طلباتي',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
              ...requests.map((row) => Card(
                  child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                                '${row['plan_snapshot']['name']} • ${_statuses[row['status']] ?? row['status']}'),
                            Text('رقم الطلب: ${row['id']}'),
                            Text(
                                '${row['plan_snapshot']['price']} ${row['plan_snapshot']['currency']} • ${row['plan_snapshot']['duration_days']} يومًا'),
                            if (row['admin_message'] != null)
                              Text(row['admin_message'] as String),
                            if (['new', 'clarification']
                                .contains(row['status']))
                              FilledButton(
                                  onPressed: _busy ? null : () => _proof(row),
                                  child: const Text(
                                      'إرفاق الإيصال / تقديم التوضيح')),
                            if (!['active', 'rejected', 'cancelled']
                                .contains(row['status']))
                              TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () async {
                                          try {
                                            await widget.gateway.sendSubscription(
                                                'POST',
                                                'requests/${row['id']}/cancel',
                                                body: {
                                                  'version': row['version']
                                                });
                                            await _load();
                                          } catch (e) {
                                            if (mounted)
                                              setState(
                                                  () => _error = e.toString());
                                          }
                                        },
                                  child: const Text('إلغاء الطلب')),
                          ])))),
              const Text('سجل الاشتراكات',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
              ...periods.map((p) => ListTile(
                  title: Text(p['plan_snapshot']['name'] as String),
                  subtitle: Text(
                      '${_date(p['starts_at'])} — ${_date(p['ends_at'])}${p['superseded'] == true ? ' · استبدلت بترقية' : ''}'))),
              const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                      'انتهاء الاشتراك لا يحذف الأرصدة أو العمليات السابقة، ولا يمنع مراجعة القرارات العالقة. تصفح متجر عام لا ينشئ ارتباطًا ماليًا.')),
            ])));
  }
}
