import 'dart:convert';
import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import '../widgets/maqwati_navigation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../models/app_models.dart';
import '../models/storefront_models.dart';
import '../services/fin08_api_client.dart';
import '../services/fin13_ledger_gateway.dart';

List<Map<String, dynamic>> _rows(dynamic value) => (value as List? ?? [])
    .map((r) => Map<String, dynamic>.from(r as Map))
    .toList();
const _staffStates = {
  'invited': 'دعوة بانتظار القبول',
  'active': 'نشط',
  'disabled': 'معطل',
  'removed': 'أزيل الارتباط'
};
String _day(dynamic date) => date is DateTime
    ? date.toIso8601String().split('T').first
    : date?.toString().split('T').first ?? '—';

class MerchantStaffScreen extends StatefulWidget {
  const MerchantStaffScreen({super.key, required this.gateway});
  final Fin08HttpClaimsGateway gateway;
  @override
  State<MerchantStaffScreen> createState() => _MerchantStaffScreenState();
}

class _MerchantStaffScreenState extends State<MerchantStaffScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = false;
  bool _may(String p) =>
      List<String>.from(_data?['management_permissions'] as List? ?? [])
          .any((v) => v == '*' || v == p);
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final value = await widget.gateway.sendStaff('GET', 'members');
      if (mounted)
        setState(() {
          _data = value;
          _error = null;
        });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(String route, Map<String, dynamic> body) async {
    setState(() => _busy = true);
    try {
      await widget.gateway.sendStaff('POST', route, body: body);
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit(
      {Map<String, dynamic>? member,
      bool customRole = false,
      Map<String, dynamic>? existingRole}) async {
    final allowed =
            List<String>.from(_data?['allowed_permissions'] as List? ?? []),
        labels = Map<String, dynamic>.from(
            _data?['permission_labels'] as Map? ?? {});
    final templates = _rows(_data?['templates']);
    var name = member?['name'] as String? ??
            existingRole?['name'] as String? ??
            '',
        phone = '',
        reason = '',
        role = member?['role_key'] as String? ?? 'cashier';
    final selected = Set<String>.from((member?['permissions'] ??
        existingRole?['permissions'] ??
        templates.where((t) => t['id'] == role).firstOrNull?['permissions'] ??
        []) as List);
    final form = GlobalKey<FormState>();
    final value = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                  title: Text(customRole
                      ? 'دور مخصص'
                      : member == null
                          ? 'دعوة موظف مستقل'
                          : 'صلاحيات الموظف'),
                  content: SizedBox(
                      width: 500,
                      child: SingleChildScrollView(
                          child: Form(
                              key: form,
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (member == null)
                                      TextFormField(
                                          initialValue: name,
                                          decoration: InputDecoration(
                                              labelText: customRole
                                                  ? 'اسم الدور'
                                                  : 'اسم الموظف'),
                                          onChanged: (v) => name = v,
                                          validator: (v) =>
                                              (v?.trim().length ?? 0) < 2
                                                  ? 'أدخل اسمًا صحيحًا'
                                                  : null)
                                    else
                                      Text(member['name'] as String),
                                    if (member == null && !customRole)
                                      TextFormField(
                                          decoration: const InputDecoration(
                                              labelText:
                                                  'هاتف الموظف للدخول المستقل'),
                                          keyboardType: TextInputType.phone,
                                          onChanged: (v) => phone = v,
                                          validator: (v) =>
                                              v?.trim().isEmpty != false
                                                  ? 'أدخل الهاتف'
                                                  : null),
                                    if (!customRole)
                                      DropdownButtonFormField<String>(
                                          isExpanded: true,
                                          initialValue: role,
                                          decoration: const InputDecoration(
                                              labelText: 'الدور الأساسي'),
                                          items: templates
                                              .map((t) => DropdownMenuItem(
                                                  value: t['id'] as String,
                                                  child: Text(
                                                      t['name'] as String)))
                                              .toList(),
                                          onChanged: (v) => update(() {
                                                role = v!;
                                                selected
                                                  ..clear()
                                                  ..addAll(List<
                                                          String>.from(templates
                                                              .firstWhere((t) =>
                                                                  t['id'] == v)[
                                                          'permissions'] as List)
                                                      .where(allowed.contains));
                                              })),
                                    if (!customRole &&
                                        _rows(_data?['roles']).isNotEmpty)
                                      DropdownButtonFormField<String>(
                                          isExpanded: true,
                                          decoration: const InputDecoration(
                                              labelText:
                                                  'أو نسخ صلاحيات دور مخصص'),
                                          items: _rows(_data?['roles'])
                                              .map((r) => DropdownMenuItem(
                                                  value: r['id'] as String,
                                                  child: Text(
                                                      r['name'] as String)))
                                              .toList(),
                                          onChanged: (id) => update(() {
                                                role = 'custom';
                                                selected
                                                  ..clear()
                                                  ..addAll(List<
                                                      String>.from(_rows(
                                                              _data?['roles'])
                                                          .firstWhere((r) =>
                                                              r['id'] ==
                                                              id)['permissions']
                                                      as List));
                                              })),
                                    const Padding(
                                        padding:
                                            EdgeInsets.symmetric(vertical: 10),
                                        child: Text(
                                            'الصلاحيات ضمن ما تسمح به الباقة. لا صلاحية لموافقة العميل نيابة عنه.')),
                                    ...allowed.map((permission) =>
                                        CheckboxListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            title: Text(
                                                labels[permission] as String? ??
                                                    permission),
                                            value:
                                                selected.contains(permission),
                                            onChanged: (checked) => update(() {
                                                  checked == true
                                                      ? selected.add(permission)
                                                      : selected
                                                          .remove(permission);
                                                }))),
                                    TextFormField(
                                        decoration: const InputDecoration(
                                            labelText: 'سبب الدعوة أو التعديل'),
                                        maxLength: 500,
                                        onChanged: (v) => reason = v,
                                        validator: (v) =>
                                            (v?.trim().length ?? 0) < 3
                                                ? 'وضح السبب'
                                                : null),
                                  ])))),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('رجوع')),
                    FilledButton(
                        onPressed: () {
                          if (form.currentState!.validate())
                            Navigator.pop(context, {
                              'name': name,
                              'phone': phone,
                              'role_key': role,
                              'permissions':
                                  selected.where(allowed.contains).toList(),
                              'reason': reason,
                              if (member != null) 'version': member['version'],
                              if (existingRole != null)
                                'version': existingRole['version']
                            });
                        },
                        child: const Text('حفظ'))
                  ],
                )));
    if (value == null || !mounted) return;
    await _save(
        customRole
            ? 'roles${existingRole == null ? '' : '/${existingRole['id']}'}'
            : member == null
                ? 'members'
                : 'members/${member['id']}',
        value);
  }

  Future<void> _status(Map<String, dynamic> member, String status) async {
    var reason = '';
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: Text(_staffStates[status]!),
                content: Form(
                    key: form,
                    child: TextFormField(
                        decoration: const InputDecoration(
                            labelText: 'السبب — لا تحذف العمليات السابقة'),
                        maxLength: 500,
                        onChanged: (v) => reason = v,
                        validator: (v) =>
                            (v?.trim().length ?? 0) < 3 ? 'وضح السبب' : null)),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('رجوع')),
                  FilledButton(
                      onPressed: () {
                        if (form.currentState!.validate())
                          Navigator.pop(context, true);
                      },
                      child: const Text('تأكيد'))
                ]));
    if (ok == true && mounted)
      await _save('members/${member['id']}',
          {'status': status, 'version': member['version'], 'reason': reason});
  }

  Future<void> _activity() async {
    try {
      final rows =
          _rows((await widget.gateway.sendStaff('GET', 'activity'))['items']);
      if (!mounted) return;
      await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
                  title: const Text('نشاط الموظفين'),
                  content: SizedBox(
                      width: 500,
                      height: 440,
                      child: ListView(
                          children: rows
                              .map((r) => ListTile(
                                  title: Text(_rows(_data?['items'])
                                          .where((m) =>
                                              m['id'] == r['membership_id'])
                                          .firstOrNull?['name'] as String? ??
                                      'موظف'),
                                  subtitle: Text(
                                      '${r['outcome'] == 'completed_transaction' ? 'عملية مكتملة' : 'وصول مصرح'} • ${_day(r['created_at'])}')))
                              .toList())),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('إغلاق'))
                  ]));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(title: const Text('موظفو المتجر'), actions: [
        IconButton(
            onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh))
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        const Text(
            'لكل موظف دخوله الخاص. الدعوة تظهر له في «حسابات العمل» بعد توثيق هاتفه؛ لا تشارك بيانات المالك.'),
        Text(
            'حد النشطين: ${_data?['limits']?['active_staff'] ?? 'غير محدود'} • إجمالي الحسابات: ${_data?['limits']?['total_staff'] ?? 'غير محدود'}'),
        Wrap(spacing: 8, children: [
          FilledButton(
              onPressed: _busy ||
                      !_may('staff.manage') ||
                      (_data?['allowed_permissions'] as List? ?? []).isEmpty
                  ? null
                  : () => _edit(),
              child: const Text('دعوة موظف')),
          OutlinedButton(
              onPressed: _busy || !_may('staff.permissions')
                  ? null
                  : () => _edit(customRole: true),
              child: const Text('دور مخصص')),
          TextButton(
              onPressed: _busy || !_may('staff.activity') ? null : _activity,
              child: const Text('سجل النشاط'))
        ]),
        ..._rows(_data?['items']).map((member) => Card(
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(member['name'] as String,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text(
                          '${member['phone']} • ${_staffStates[member['status']] ?? ''}'),
                      Text(
                          'أضيف: ${_day(member['created_at'])} • آخر نشاط: ${_day(member['last_seen_at'])}'),
                      Text(
                          'الصلاحيات الفعلية: ${List<String>.from(member['effective_permissions'] as List? ?? []).map((p) => (_data?['permission_labels'] as Map?)?[p] ?? p).join('، ')}'),
                      if (member['status'] != 'removed')
                        Wrap(spacing: 8, children: [
                          TextButton(
                              onPressed: _busy || !_may('staff.permissions')
                                  ? null
                                  : () => _edit(member: member),
                              child: const Text('الصلاحيات')),
                          if (member['status'] == 'active')
                            TextButton(
                                onPressed: _busy || !_may('staff.manage')
                                    ? null
                                    : () => _status(member, 'disabled'),
                                child: const Text('تعطيل')),
                          if (member['status'] == 'disabled' &&
                              member['employee_id'] != null)
                            TextButton(
                                onPressed: _busy || !_may('staff.manage')
                                    ? null
                                    : () => _status(member, 'active'),
                                child: const Text('إعادة التفعيل')),
                          TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _status(member, 'removed'),
                              child: const Text('إزالة الارتباط'))
                        ])
                    ])))),
        ..._rows(_data?['roles']).map((role) => ListTile(
            title: Text(role['name'] as String),
            trailing: IconButton(
                icon: const Icon(Icons.edit),
                onPressed: _busy
                    ? null
                    : () => _edit(customRole: true, existingRole: role)))),
      ]));
}

class StaffHubScreen extends StatefulWidget {
  const StaffHubScreen({super.key, required this.gateway});
  final Fin08HttpClaimsGateway gateway;
  @override
  State<StaffHubScreen> createState() => _StaffHubScreenState();
}

class _StaffHubScreenState extends State<StaffHubScreen> {
  Map<String, dynamic>? _data;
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
      final data = await widget.gateway.sendStaff('GET', 'mine');
      if (mounted)
        setState(() {
          _data = data;
          _error = null;
        });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(title: const Text('حسابات العمل'), actions: [
        IconButton(
            onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh))
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (_data?['verified_phone_available'] == false)
          const Text(
              'أعد تسجيل الدخول برمز تحقق حديث لمزامنة هاتف العمل الموثق. لن تحتاج بيانات دخول صاحب المتجر.'),
        const Text(
            'اختر مساحة المتجر التي منحك مالكها عضوية مستقلة. كل متجر وصلاحياته معزولان.'),
        if (_data != null && _rows(_data!['items']).isEmpty)
          const ListTile(
              title: Text('لا توجد دعوات أو عضويات عمل لهذا الحساب.')),
        ..._rows(_data?['items']).map((member) => Card(
            child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(member['merchant_name'] as String),
                      Text(_staffStates[member['status']] ?? ''),
                      if (member['status'] == 'invited')
                        FilledButton(
                            onPressed: _busy
                                ? null
                                : () async {
                                    setState(() => _busy = true);
                                    try {
                                      await widget.gateway.sendStaff(
                                          'POST', '${member['id']}/accept',
                                          body: {});
                                      await _load();
                                    } catch (e) {
                                      if (mounted)
                                        setState(() {
                                          _error = e.toString();
                                          _busy = false;
                                        });
                                    }
                                  },
                            child: const Text('قبول الدعوة بحسابي المستقل')),
                      if (member['status'] == 'active')
                        FilledButton(
                            onPressed: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                    builder: (_) => StaffWorkspaceScreen(
                                        gateway: widget.gateway.forWorkspace(
                                            member['merchant_id'] as String),
                                        member: member,
                                        personalGateway: widget.gateway))),
                            child: const Text('فتح مساحة المتجر')),
                    ])))),
      ]));
}

class StaffWorkspaceScreen extends StatefulWidget {
  const StaffWorkspaceScreen(
      {super.key,
      required this.gateway,
      required this.member,
      required this.personalGateway});
  final Fin08HttpClaimsGateway gateway, personalGateway;
  final Map<String, dynamic> member;
  @override
  State<StaffWorkspaceScreen> createState() => _StaffWorkspaceScreenState();
}

class _StaffWorkspaceScreenState extends State<StaffWorkspaceScreen> {
  List<Fin08MerchantContact> _contacts = [];
  List<Fin08MerchantRelationship> _relationships = [];
  String? _cursor, _error;
  bool _busy = false;
  Set<String> _permissions = {};
  bool _can(String p) => _permissions.contains(p);
  @override
  void initState() {
    super.initState();
    _permissions =
        Set<String>.from(widget.member['effective_permissions'] as List? ?? []);
    _load();
  }

  Future<void> _load({bool more = false}) async {
    setState(() => _busy = true);
    try {
      final members = _rows(
          (await widget.personalGateway.sendStaff('GET', 'mine'))['items']);
      final current =
          members.where((m) => m['id'] == widget.member['id']).firstOrNull;
      if (current == null || current['status'] != 'active')
        throw const Fin08ApiError('سحبت صلاحية مساحة العمل.');
      if (mounted)
        setState(() => _permissions =
            Set<String>.from(current['effective_permissions'] as List? ?? []));
      if (_can('clients.read')) {
        final data = await widget.gateway
            .merchantContacts(cursor: more ? _cursor : null);
        if (mounted)
          setState(() {
            _contacts = more ? [..._contacts, ...data.items] : data.items;
            _cursor = data.nextCursor;
          });
        final rel = await widget.gateway.merchantRelationships();
        if (mounted) setState(() => _relationships = rel.items);
      }
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted)
        setState(() {
          _error = e.toString();
          _contacts = [];
          _relationships = [];
          _permissions = {};
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _newContact() async {
    var name = '', phone = '';
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('إضافة عميل'),
                content: Form(
                    key: form,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      TextFormField(
                          decoration: const InputDecoration(labelText: 'الاسم'),
                          onChanged: (v) => name = v,
                          validator: (v) => (v?.trim().length ?? 0) < 2
                              ? 'أدخل الاسم'
                              : null),
                      TextFormField(
                          decoration:
                              const InputDecoration(labelText: 'الهاتف'),
                          keyboardType: TextInputType.phone,
                          onChanged: (v) => phone = v,
                          validator: (v) =>
                              v?.isNotEmpty == true ? null : 'أدخل الهاتف')
                    ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('رجوع')),
                  FilledButton(
                      onPressed: () {
                        if (form.currentState!.validate())
                          Navigator.pop(context, true);
                      },
                      child: const Text('حفظ'))
                ]));
    if (ok == true) {
      try {
        await widget.gateway.createMerchantContact(name: name, phone: phone);
        await _load();
      } catch (e) {
        if (mounted) setState(() => _error = e.toString());
      }
    }
  }

  Future<void> _claim(Fin08MerchantContact contact, MovementType type) async {
    var amount = '', description = '';
    var currency = CurrencyCode.yer;
    final form = GlobalKey<FormState>();
    final key = 'staff-${DateTime.now().microsecondsSinceEpoch}';
    final ok = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                    title: Text(
                        '${type == MovementType.payment ? 'تسجيل مبلغ مستلم' : 'إضافة دين'} — ${contact.name}'),
                    content: Form(
                        key: form,
                        child: SingleChildScrollView(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                              TextFormField(
                                  decoration: const InputDecoration(
                                      labelText: 'المبلغ'),
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  onChanged: (v) => amount = v,
                                  validator: (v) => RegExp(r'^\d+(\.\d{1,4})?$')
                                          .hasMatch(v ?? '')
                                      ? null
                                      : 'أدخل مبلغًا صحيحًا'),
                              DropdownButtonFormField<CurrencyCode>(
                                  initialValue: currency,
                                  decoration: const InputDecoration(
                                      labelText: 'العملة'),
                                  items: CurrencyCode.values
                                      .map((v) => DropdownMenuItem(
                                          value: v,
                                          child: Text(v.name.toUpperCase())))
                                      .toList(),
                                  onChanged: (v) =>
                                      update(() => currency = v!)),
                              TextFormField(
                                  decoration:
                                      const InputDecoration(labelText: 'الوصف'),
                                  maxLength: 500,
                                  onChanged: (v) => description = v),
                              const Text(
                                  'يسجل الطلب باسم منفذه الحقيقي. لا يدخل الرصيد المعتمد دون موافقة الطرف الآخر وفق النظام.')
                            ]))),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('رجوع')),
                      FilledButton(
                          onPressed: () {
                            if (form.currentState!.validate())
                              Navigator.pop(context, true);
                          },
                          child: const Text('إرسال للموافقة'))
                    ])));
    if (ok == true && mounted) {
      setState(() => _busy = true);
      try {
        await widget.gateway.createMerchantClaim(
            contactId: contact.id,
            amount: Decimal.parse(amount),
            currency: currency,
            idempotencyKey: key,
            description: description,
            type: type);
        await _load();
      } catch (e) {
        if (mounted)
          setState(() => _error = '$e تحقق من السجل قبل إعادة التسجيل.');
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _claims(Fin08MerchantContact contact) async {
    try {
      final claims = await widget.gateway.merchantClaims(contact.id);
      if (!mounted) return;
      await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
                  title: Text('عمليات ${contact.name}'),
                  content: SizedBox(
                      width: 500,
                      height: 420,
                      child: ListView(
                          children: claims.items
                              .map((r) => ListTile(
                                  title: Text(
                                      '${r.type == MovementType.payment ? 'دفعة' : 'دين'} ${r.amount} ${r.currency.name.toUpperCase()}'),
                                  subtitle: Text('${r.stage.labelFor(r.type)} • ${r.executorName ?? 'صاحب المتجر'} • ${_day(r.createdAt)}')))
                              .toList())),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('إغلاق'))
                  ]));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(
          title: Text(widget.member['merchant_name'] as String),
          actions: [
            IconButton(
                onPressed: _busy ? null : () => _load(),
                icon: const Icon(Icons.refresh))
          ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        Text('مساحة الموظف: ${widget.member['name']}'),
        const Text(
            'تُعاد مراجعة الصلاحيات في الخادم عند كل طلب. لا تغيّر هذه المساحة حسابك الشخصي.'),
        Wrap(spacing: 8, children: [
          if (_can('reports.read') || _can('reports.own.read'))
            OutlinedButton(
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => StaffReportsScreen(
                            gateway: widget.gateway,
                            own: !_can('reports.read'),
                            canExport: _can('statements.export')))),
                child: Text(_can('reports.read')
                    ? 'التقارير المالية'
                    : 'ملخص عملياتي المعتمدة')),
          if (_can('clients.create'))
            FilledButton(
                onPressed: _busy ? null : _newContact,
                child: const Text('إضافة عميل')),
          if (['store.read', 'store.edit', 'offers.edit', 'media.edit']
              .any(_can))
            OutlinedButton(
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => StaffStoreEditor(
                            gateway: widget.gateway,
                            permissions: _permissions))),
                child: const Text('المتجر والعروض والصور')),
          if (_can('bookings.read'))
            OutlinedButton(
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => StaffBookingsScreen(
                            gateway: widget.gateway,
                            canManage: _can('bookings.manage')))),
                child: const Text('حجوزات المتجر')),
          if (_can('staff.read'))
            OutlinedButton(
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) =>
                            MerchantStaffScreen(gateway: widget.gateway))),
                child: const Text('إدارة الموظفين المفوضة'))
        ]),
        ..._contacts.map((contact) {
          final relation = _relationships
              .where((r) => r.contactId == contact.id && r.canOpenLedger)
              .firstOrNull;
          return Card(
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(contact.name),
                        Text(contact.phone),
                        if (_can('clients.edit'))
                          TextButton(
                              onPressed: () async {
                                final controller =
                                    TextEditingController(text: contact.name);
                                final value = await showDialog<String>(
                                    context: context,
                                    builder: (dialogContext) => AlertDialog(
                                            title: const Text(
                                                'اسم العميل في المتجر'),
                                            content: TextField(
                                                controller: controller,
                                                maxLength: 160),
                                            actions: [
                                              TextButton(
                                                  onPressed: () =>
                                                      Navigator.pop(
                                                          dialogContext),
                                                  child: const Text('إلغاء')),
                                              FilledButton(
                                                  onPressed: () =>
                                                      Navigator.pop(
                                                          dialogContext,
                                                          controller.text
                                                              .trim()),
                                                  child: const Text('حفظ'))
                                            ]));
                                if (value == null || value.length < 2) return;
                                try {
                                  await widget.gateway
                                      .editStaffContact(contact.id, value);
                                  await _load();
                                } catch (e) {
                                  if (mounted)
                                    ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text(e.toString())));
                                }
                              },
                              child: const Text('تعديل اسم العميل')),
                        Wrap(spacing: 8, children: [
                          if (_can('payments.create'))
                            TextButton(
                                onPressed: _busy
                                    ? null
                                    : () =>
                                        _claim(contact, MovementType.payment),
                                child: const Text('استلام مبلغ')),
                          if (_can('debts.create'))
                            TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _claim(contact, MovementType.debt),
                                child: const Text('إضافة دين')),
                          if ([
                            'operations.read',
                            'operations.own.read',
                            'statements.read'
                          ].any(_can))
                            TextButton(
                                onPressed:
                                    _busy ? null : () => _claims(contact),
                                child: const Text('العمليات المسموحة')),
                          if (relation != null &&
                              [
                                'balances.read',
                                'statements.read',
                                'merchant.decisions',
                                'operations.read'
                              ].any(_can))
                            TextButton(
                                onPressed: () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                        builder: (_) => StaffLedgerScreen(
                                            gateway: widget.gateway,
                                            relationship: relation,
                                            permissions: _permissions))),
                                child: const Text('الكشف والمراجعة'))
                        ])
                      ])));
        }),
        if (_cursor != null)
          TextButton(
              onPressed: _busy ? null : () => _load(more: true),
              child: const Text('المزيد من العملاء')),
      ]));
}

class StaffStoreEditor extends StatefulWidget {
  const StaffStoreEditor(
      {super.key, required this.gateway, required this.permissions});
  final Fin08HttpClaimsGateway gateway;
  final Set<String> permissions;
  @override
  State<StaffStoreEditor> createState() => _StaffStoreEditorState();
}

class _StaffStoreEditorState extends State<StaffStoreEditor> {
  StorefrontRecord? _record;
  String? _error;
  bool _busy = false, _open = false;
  String _name = '', _market = '', _governorate = '', _location = '';
  StorefrontBanner? _banner;
  List<StorefrontAd> _ads = [];
  List<StorefrontMedia> _media = [];
  bool _can(String p) => widget.permissions.contains(p);
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final value = await widget.gateway.merchantStorefront();
      if (mounted)
        setState(() {
          _record = value;
          _name = value.storeName;
          _market = value.market;
          _governorate = value.governorate;
          _location = value.locationUrl;
          _open = value.isOpen;
          _banner = value.banner;
          _ads = [...value.ads];
          _media = [...value.media];
          _error = null;
        });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await widget.gateway.saveMerchantStorefront(StorefrontDraft(
          storeName: _name,
          market: _market,
          governorate: _governorate,
          locationUrl: _location,
          isOpen: _open,
          banner: _banner,
          ads: _ads,
          media: _media));
      await _load();
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('حفظ الخادم التعديل باسم منفذه الحقيقي.')));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _mime(List<int> bytes, String name, {bool video = false}) {
    if (video) {
      final ext = name.toLowerCase().split('.').last;
      if (!['mp4', 'webm', 'mov'].contains(ext))
        throw const FormatException('اختر فيديو MP4 أو WebM أو MOV.');
      return ext == 'mov' ? 'video/quicktime' : 'video/$ext';
    }
    if (bytes.length >= 12 && bytes[0] == 137) return 'image/png';
    if (bytes.length >= 12 && bytes[0] == 255) return 'image/jpeg';
    if (bytes.length >= 12 && String.fromCharCodes(bytes.take(4)) == 'RIFF')
      return 'image/webp';
    throw const FormatException('اختر صورة PNG أو JPEG أو WebP.');
  }

  Future<void> _pick({bool banner = false, bool video = false}) async {
    try {
      final picker = ImagePicker();
      final file = video
          ? await picker.pickVideo(source: ImageSource.gallery)
          : await picker.pickImage(source: ImageSource.gallery);
      if (file == null) return;
      if (await file.length() > 8000000)
        throw const FormatException('الوسيط لا يتجاوز 8 ميجابايت.');
      final bytes = await file.readAsBytes();
      final mime = _mime(bytes, file.name, video: video);
      if (mounted)
        setState(() {
          if (banner) {
            _banner = StorefrontBanner(mime: mime, base64: base64Encode(bytes));
          } else {
            _media.add(StorefrontMedia(
                id: 'staff-${DateTime.now().microsecondsSinceEpoch}',
                kind: video ? 'video' : 'image',
                mime: mime,
                caption: '',
                dataBase64: base64Encode(bytes)));
          }
        });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _offer({int? index}) async {
    var title = index == null ? '' : _ads[index].title,
        body = index == null ? '' : _ads[index].body;
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: Text(index == null ? 'عرض جديد' : 'تعديل العرض'),
                content: Form(
                    key: form,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      TextFormField(
                          initialValue: title,
                          maxLength: 120,
                          decoration:
                              const InputDecoration(labelText: 'العنوان'),
                          onChanged: (v) => title = v,
                          validator: (v) => v?.trim().isEmpty != false
                              ? 'أدخل عنوانًا'
                              : null),
                      TextFormField(
                          initialValue: body,
                          maxLength: 500,
                          decoration:
                              const InputDecoration(labelText: 'تفاصيل العرض'),
                          onChanged: (v) => body = v)
                    ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('رجوع')),
                  FilledButton(
                      onPressed: () {
                        if (form.currentState!.validate())
                          Navigator.pop(context, true);
                      },
                      child: const Text('حفظ في المسودة'))
                ]));
    if (ok == true && mounted)
      setState(() {
        final old = index == null ? null : _ads[index];
        final offer = StorefrontAd(
            title: title,
            body: body,
            imageMime: old?.imageMime,
            imageBase64: old?.imageBase64,
            expiresAt: old?.expiresAt);
        if (index == null) {
          _ads.add(offer);
        } else {
          _ads[index] = offer;
        }
      });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(
          title: const Text('إدارة المتجر بصلاحية الموظف'),
          actions: [
            IconButton(
                onPressed: _busy ? null : _load,
                icon: const Icon(Icons.refresh))
          ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (_record != null) ...[
          TextFormField(
              key: ValueKey('name-${_record!.updatedAt}'),
              initialValue: _name,
              enabled: _can('store.edit'),
              decoration: const InputDecoration(labelText: 'اسم المتجر'),
              onChanged: (v) => _name = v),
          TextFormField(
              key: ValueKey('market-${_record!.updatedAt}'),
              initialValue: _market,
              enabled: _can('store.edit'),
              decoration: const InputDecoration(labelText: 'السوق'),
              onChanged: (v) => _market = v),
          TextFormField(
              key: ValueKey('governorate-${_record!.updatedAt}'),
              initialValue: _governorate,
              enabled: _can('store.edit'),
              decoration: const InputDecoration(labelText: 'المحافظة'),
              onChanged: (v) => _governorate = v),
          TextFormField(
              key: ValueKey('location-${_record!.updatedAt}'),
              initialValue: _location,
              enabled: _can('store.edit'),
              decoration: const InputDecoration(labelText: 'رابط الموقع'),
              onChanged: (v) => _location = v),
          SwitchListTile(
              title: const Text('المتجر مفتوح'),
              value: _open,
              onChanged:
                  _can('store.edit') ? (v) => setState(() => _open = v) : null),
          if (_banner != null)
            Image.memory(base64Decode(_banner!.base64),
                height: 150,
                fit: BoxFit.contain,
                errorBuilder: (_, error, stack) =>
                    const Text('تعذر عرض البانر')),
          if (_can('media.edit'))
            Wrap(spacing: 8, children: [
              OutlinedButton(
                  onPressed: _busy ? null : () => _pick(banner: true),
                  child: const Text('تغيير البانر')),
              OutlinedButton(
                  onPressed: _busy ? null : () => _pick(),
                  child: const Text('صورة جديدة')),
              OutlinedButton(
                  onPressed: _busy ? null : () => _pick(video: true),
                  child: const Text('فيديو جديد'))
            ]),
          ...List.generate(
              _media.length,
              (i) => ListTile(
                  title: Text(_media[i].kind == 'video' ? 'فيديو' : 'صورة'),
                  subtitle: Text(_media[i].caption),
                  trailing: _can('media.edit')
                      ? IconButton(
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => setState(() => _media.removeAt(i)))
                      : null)),
          const Text('العروض',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          if (_can('offers.edit'))
            TextButton(
                onPressed: _busy ? null : () => _offer(),
                child: const Text('إضافة عرض')),
          ...List.generate(
              _ads.length,
              (i) => ListTile(
                  title: Text(_ads[i].title),
                  subtitle: Text(_ads[i].body),
                  trailing: _can('offers.edit')
                      ? Wrap(children: [
                          IconButton(
                              icon: const Icon(Icons.edit),
                              onPressed: () => _offer(index: i)),
                          IconButton(
                              icon: const Icon(Icons.pause_circle_outline),
                              tooltip: 'إيقاف نشر العرض',
                              onPressed: () => setState(() => _ads.removeAt(i)))
                        ])
                      : null)),
          if (['store.edit', 'media.edit', 'offers.edit'].any(_can))
            FilledButton(
                onPressed: _busy ? null : _save,
                child: const Text('حفظ التغييرات في الخادم')),
          const Text(
              'التعديلات تبقى مسودة على الجهاز إلى أن يؤكد الخادم حفظها. تخضع الوسائط وحدودها ومراجعتها لسياسة المتجر والباقة.'),
        ],
      ]));
}

class StaffLedgerScreen extends StatefulWidget {
  const StaffLedgerScreen(
      {super.key,
      required this.gateway,
      required this.relationship,
      required this.permissions});
  final Fin08HttpClaimsGateway gateway;
  final Fin08MerchantRelationship relationship;
  final Set<String> permissions;
  @override
  State<StaffLedgerScreen> createState() => _StaffLedgerScreenState();
}

class _StaffLedgerScreenState extends State<StaffLedgerScreen> {
  List<Map<String, dynamic>> _operations = [];
  Fin13Balances? _balances;
  String? _error, _cursor;
  bool _busy = false;
  bool _can(String p) => widget.permissions.contains(p);
  String get _base => 'v1/relationships/${widget.relationship.id}';
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    setState(() => _busy = true);
    try {
      final data = await widget.gateway.sendFinancial(
          'GET', '$_base/operations', query: {
        'limit': '50',
        if (more && _cursor != null) 'cursor': _cursor!
      });
      final balances = _can('balances.read')
          ? await Fin13HttpLedgerGateway(widget.gateway)
              .balances(widget.relationship.id)
          : null;
      if (mounted)
        setState(() {
          _operations = more
              ? [..._operations, ..._rows(data['items'])]
              : _rows(data['items']);
          _cursor = data['next_cursor'] as String?;
          _balances = balances;
          _error = null;
        });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decision(Map<String, dynamic> row, bool accept) async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title:
                    Text(accept ? 'موافقة من جهة التاجر' : 'رفض من جهة التاجر'),
                content: Text(
                    '${row['amount']} ${row['currency']} — القرار يخص جهة التاجر فقط. لا يوافق الموظف نيابة عن العميل.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('رجوع')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('تأكيد'))
                ]));
    if (yes != true) return;
    setState(() => _busy = true);
    try {
      await widget.gateway.sendFinancial(
          'POST', '$_base/operations/${row['id']}/decision',
          body: {'decision': accept ? 'accept' : 'reject'});
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _statement() async {
    var unit = CurrencyCode.yer;
    DateTime from = DateTime(DateTime.now().year, DateTime.now().month, 1),
        to = DateTime.now();
    final ok = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                    title: const Text('كشف الدفتر المعتمد'),
                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                      DropdownButtonFormField<CurrencyCode>(
                          initialValue: unit,
                          items: CurrencyCode.values
                              .map((v) => DropdownMenuItem(
                                  value: v, child: Text(v.name.toUpperCase())))
                              .toList(),
                          onChanged: (v) => update(() => unit = v!)),
                      TextButton(
                          onPressed: () async {
                            final d = await showDatePicker(
                                context: context,
                                initialDate: from,
                                firstDate: DateTime(2000),
                                lastDate: to);
                            if (d != null) update(() => from = d);
                          },
                          child: Text('من ${_day(from)}')),
                      TextButton(
                          onPressed: () async {
                            final d = await showDatePicker(
                                context: context,
                                initialDate: to,
                                firstDate: from,
                                lastDate: DateTime.now());
                            if (d != null) update(() => to = d);
                          },
                          child: Text('إلى ${_day(to)}'))
                    ]),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('رجوع')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('عرض'))
                    ])));
    if (ok != true) return;
    try {
      final report = await Fin13HttpLedgerGateway(widget.gateway)
          .statement(widget.relationship.id, unit, _day(from), _day(to));
      final text =
          'كشف معتمد — ${widget.relationship.contactName}\n${report.from} — ${report.to} • ${unit.name.toUpperCase()}\nافتتاحي: ${report.openingBalance}\nديون معتمدة: ${report.approvedDebts}\nمدفوعات معتمدة: ${report.approvedPayments}\nختامي: ${report.closingBalance}\n' +
              report.entries
                  .map((e) =>
                      '${_day(e.postedAt)} • ${e.type == MovementType.debt ? 'دين' : 'دفعة'} • ${e.amount} ${e.currency.name.toUpperCase()}')
                  .join('\n');
      if (!mounted) return;
      await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
                  title: const Text('كشف معتمد — عملة واحدة'),
                  content: SingleChildScrollView(child: SelectableText(text)),
                  actions: [
                    if (_can('statements.export'))
                      TextButton(
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: text));
                            if (context.mounted)
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text(
                                          'نُسخ كشف الحساب للمشاركة اليدوية.')));
                          },
                          child: const Text('نسخ الكشف')),
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('إغلاق'))
                  ]));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(title: Text(widget.relationship.contactName), actions: [
        IconButton(
            onPressed: _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh))
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (_balances != null)
          ..._balances!.currencies.map((b) => Card(
              child: ListTile(
                  title: Text('${b.net} ${b.currency.name.toUpperCase()}'),
                  subtitle: Text(
                      'ديون معتمدة ${b.approvedDebts} • مدفوعات معتمدة ${b.approvedPayments}')))),
        if (_can('statements.read'))
          OutlinedButton(
              onPressed: _busy ? null : _statement,
              child: const Text('عرض كشف معتمد')),
        const Text('الطلبات وحالاتها — الموافقة للطرف الآخر وحده'),
        ..._operations.map((row) => Card(
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '${row['operation_type'] == 'payment' ? 'دفعة' : 'دين'} ${row['amount']} ${row['currency']}'),
                      Text(row['status'] == 'pending'
                          ? 'بانتظار الطرف الآخر'
                          : row['status'] == 'approved'
                              ? 'معتمد'
                              : 'مرفوض'),
                      Text(
                          'المنفذ: ${row['executor_name'] ?? row['executed_by'] ?? 'سجل سابق'}'),
                      if (_can('merchant.decisions') &&
                          row['status'] == 'pending' &&
                          row['created_by_role'] == 'customer')
                        Wrap(children: [
                          TextButton(
                              onPressed:
                                  _busy ? null : () => _decision(row, true),
                              child: const Text('قبول من جهة التاجر')),
                          TextButton(
                              onPressed:
                                  _busy ? null : () => _decision(row, false),
                              child: const Text('رفض'))
                        ])
                    ])))),
        if (_cursor != null)
          TextButton(
              onPressed: _busy ? null : () => _load(more: true),
              child: const Text('المزيد'))
      ]));
}

class StaffReportsScreen extends StatefulWidget {
  const StaffReportsScreen(
      {super.key,
      required this.gateway,
      required this.own,
      required this.canExport});
  final Fin08HttpClaimsGateway gateway;
  final bool own, canExport;
  @override
  State<StaffReportsScreen> createState() => _StaffReportsScreenState();
}

class _StaffReportsScreenState extends State<StaffReportsScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = false;
  DateTime? _from, _to;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final data = await widget.gateway.staffReport(
          own: widget.own,
          from: _from == null ? null : _day(_from),
          to: _to == null ? null : _day(_to));
      if (mounted)
        setState(() {
          _data = data;
          _error = null;
        });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(
          title: Text(widget.own
              ? 'ملخص عملياته المعتمدة'
              : 'التقارير المالية المعتمدة')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        const Text(
            'قيود معتمدة فقط، مع فصل العملات. لا تدخل الطلبات المعلقة في الإجماليات.'),
        Wrap(spacing: 8, children: [
          TextButton(
              onPressed: () async {
                final date = await showDatePicker(
                    context: context,
                    initialDate: _from ?? DateTime.now(),
                    firstDate: DateTime(2000),
                    lastDate: _to ?? DateTime.now());
                if (date != null) {
                  setState(() => _from = date);
                  await _load();
                }
              },
              child: Text(
                  _from == null ? 'من جميع التواريخ' : 'من ${_day(_from)}')),
          TextButton(
              onPressed: () async {
                final date = await showDatePicker(
                    context: context,
                    initialDate: _to ?? DateTime.now(),
                    firstDate: _from ?? DateTime(2000),
                    lastDate: DateTime.now());
                if (date != null) {
                  setState(() => _to = date);
                  await _load();
                }
              },
              child: Text(_to == null ? 'حتى اليوم' : 'إلى ${_day(_to)}'))
        ]),
        ..._rows(_data?['currencies']).map((r) => Card(
            child: ListTile(
                title: Text('${r['balance']} ${r['currency']}'),
                subtitle: Text(
                    'ديون: ${r['debts']} • مدفوعات: ${r['payments']} • قيود: ${r['count']}')))),
        if (widget.canExport && _data != null)
          OutlinedButton(
              onPressed: () async {
                final text =
                    'تقرير قيود معتمدة ${widget.own ? 'لموظف واحد' : 'للمتجر'}\n' +
                        _rows(_data!['currencies'])
                            .map((r) =>
                                '${r['currency']}: ديون ${r['debts']}؛ مدفوعات ${r['payments']}؛ الرصيد ${r['balance']}')
                            .join('\n');
                await Clipboard.setData(ClipboardData(text: text));
                if (context.mounted)
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('نُسخ التقرير للمشاركة اليدوية.')));
              },
              child: const Text('نسخ التقرير')),
      ]));
}

class StaffBookingsScreen extends StatefulWidget {
  const StaffBookingsScreen(
      {super.key, required this.gateway, required this.canManage});
  final Fin08HttpClaimsGateway gateway;
  final bool canManage;
  @override
  State<StaffBookingsScreen> createState() => _StaffBookingsScreenState();
}

class _StaffBookingsScreenState extends State<StaffBookingsScreen> {
  DateTime _day = DateTime.now();
  final List<BookingRecord> _rows = [];
  String? _cursor, _error;
  bool _busy = true;
  String get _date =>
      '${_day.year}-${_day.month.toString().padLeft(2, '0')}-${_day.day.toString().padLeft(2, '0')}';
  static const _labels = {
    'awaiting_confirmation': 'بانتظار التأكيد',
    'confirmed': 'مؤكد',
    'preparing': 'قيد التجهيز',
    'ready': 'جاهز',
    'collected': 'تم الاستلام',
    'cancelled': 'ملغي'
  };
  static const _next = {
    'awaiting_confirmation': ['confirmed', 'cancelled'],
    'confirmed': ['preparing', 'cancelled'],
    'preparing': ['ready', 'cancelled'],
    'ready': ['collected', 'cancelled']
  };
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    setState(() => _busy = true);
    try {
      final page = await widget.gateway
          .merchantBookings(day: _date, cursor: more ? _cursor : null);
      if (mounted)
        setState(() {
          if (!more) _rows.clear();
          _rows.addAll(page.items);
          _cursor = page.nextCursor;
          _error = null;
        });
    } catch (e) {
      if (mounted)
        setState(() =>
            _error = e is Fin08ApiError ? e.message : 'تعذر تحميل الحجوزات.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _update(BookingRecord row, String status) async {
    setState(() => _busy = true);
    try {
      await widget.gateway.updateMerchantBookingStatus(row.id, status);
      await _load();
    } catch (e) {
      if (mounted)
        setState(() {
          _error = e is Fin08ApiError ? e.message : 'تعذر تحديث الحجز.';
          _busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(title: const Text('حجوزات المتجر')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        OutlinedButton(
            onPressed: _busy
                ? null
                : () async {
                    final day = await showDatePicker(
                        context: context,
                        initialDate: _day,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100));
                    if (day != null) {
                      _day = day;
                      await _load();
                    }
                  },
            child: Text(_date)),
        if (_error != null) Text(_error!),
        if (_busy) const LinearProgressIndicator(),
        for (final row in _rows)
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${row.customerName} — ${row.item}'),
                        Text(
                            '${row.bundles} • ${row.pickupTime} • ${_labels[row.status]}'),
                        if (widget.canManage)
                          Wrap(children: [
                            for (final status
                                in _next[row.status] ?? <String>[])
                              TextButton(
                                  onPressed:
                                      _busy ? null : () => _update(row, status),
                                  child: Text(_labels[status]!))
                          ])
                      ]))),
        if (_cursor != null)
          TextButton(
              onPressed: _busy ? null : () => _load(more: true),
              child: const Text('المزيد'))
      ]));
}
