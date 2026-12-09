import 'dart:ui' show ImageFilter;

import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../features/auth/auth_input_validation.dart';
import '../../models/app_models.dart';
import '../../models/merchant_pending_models.dart';
import '../../services/app_state.dart';
import '../../theme/app_colors.dart';
import '../../theme/premium_tokens.dart';
import '../finance_display.dart';
import 'approved_customer_picker_model.dart';
import '../movement/movement_view_model.dart';

import 'quick_action_sculpture.dart';

export 'quick_action_sculpture.dart' show QuickActionKind;

/// Compact merchant (+) palette; action routing lives in the caller.
class QuickActionsSheet extends StatelessWidget {
  const QuickActionsSheet({super.key});

  static const _entries = [
    (QuickActionKind.addCustomer, 'تسجيل عميل جديد'),
    (QuickActionKind.scanCustomerCode, 'مسح الباركود'),
    (QuickActionKind.addDebt, 'تسجيل دين'),
    (QuickActionKind.addAmount, 'استلام مبلغ'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final border = BorderRadius.vertical(top: Radius.circular(24));
    return Directionality(
      textDirection: TextDirection.rtl,
      child: ClipRRect(
        key: const Key('quick_add_glass_surface'),
        borderRadius: border,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: border,
              border: Border.all(
                color: c.cardBorder.withValues(alpha: .78),
              ),
              gradient: LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [
                  c.card.withValues(alpha: dark ? .92 : .83),
                  c.pale.withValues(alpha: dark ? .89 : .73),
                ],
              ),
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 9, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 30,
                      height: 3,
                      decoration: BoxDecoration(
                        color: c.link.withValues(alpha: .37),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              'إضافة سريعة',
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.3,
                                fontWeight: FontWeight.w900,
                                color: c.text,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'إغلاق',
                          onPressed: () => Navigator.of(context).pop(),
                          iconSize: 19,
                          color: c.link,
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    for (var row = 0; row < 2; row++) ...[
                      if (row > 0) const SizedBox(height: 8),
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var col = 0; col < 2; col++) ...[
                              if (col > 0) const SizedBox(width: 8),
                              Expanded(
                                child: _QuickActionCard(
                                  action: _entries[row * 2 + col].$1,
                                  label: _entries[row * 2 + col].$2,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({required this.action, required this.label});
  final QuickActionKind action;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final visual = context.premium;
    final accents = visual.accessibleAction.colors;
    final radius = BorderRadius.circular(12);
    void open() => Navigator.of(context).pop(action);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: open,
      child: Material(
        color: c.card.withValues(alpha: .64),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: c.cardBorder.withValues(alpha: .88)),
        ),
        child: InkWell(
          key: Key('quick_action_${action.name}'),
          borderRadius: radius,
          onTap: open,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
              child: Row(
                children: [
                  QuickActionSculpture(
                    action: action,
                    highlight: Color.lerp(visual.accent, accents.first, .25)!,
                    depth: accents.last,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      label,
                      softWrap: true,
                      style: TextStyle(
                        color: c.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Explicit fallback for platforms without this app's camera scanner.
Future<bool?> showCustomerCodeManualFallback(BuildContext context) =>
    showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              icon: Icon(Icons.qr_code_scanner_rounded,
                  color: context.colors.petrol, size: 40),
              title: const Text('مسح الكود لإضافة عميل'),
              content: const Text(
                  'مسح كود مقوتي بالكاميرا متاح في نسخة Android. يمكنك إدخال رقم العميل يدويًا هنا.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('إغلاق')),
                FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: const Text('تسجيل العميل يدويًا')),
              ],
            ));

/// Payments require an approved customer. For debts, a separate merchant-only
/// pending contact can be selected before account registration; it creates
/// a private unacknowledged claim, NEVER an approved financial movement.
class MovementEntrySheet extends StatefulWidget {
  const MovementEntrySheet({
    super.key,
    required this.state,
    required this.type,
    this.merchantId,
  });

  final AppState state;
  final MovementType type;
  final String? merchantId;

  @override
  State<MovementEntrySheet> createState() => _MovementEntrySheetState();
}

class _MovementEntrySheetState extends State<MovementEntrySheet> {
  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  CurrencyCode _currency = CurrencyCode.yer;
  ApprovedCustomerOption? _selection;
  MerchantPendingContact? _pendingContact;
  final _pendingContactSelectorKey = GlobalKey<FormFieldState<ApprovedCustomerOption>>();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  bool get _isDebt => widget.type == MovementType.debt;

  String? _validateAmount(String? raw) {
    final clean = AuthInputValidation.normalizeDigits(raw ?? '')
        .replaceAll('٫', '.')
        .trim();
    if (!RegExp(r'^\d+(?:\.\d{1,2})?$').hasMatch(clean)) {
      return 'أدخل مبلغاً صحيحاً، بمنزلتين عشريتين كحد أقصى';
    }
    if (Decimal.parse(clean) <= Decimal.zero) {
      return 'يجب أن يكون المبلغ أكبر من صفر';
    }
    return null;
  }

  Future<void> _chooseCustomer(FormFieldState<ApprovedCustomerOption> field) async {
    final options = ApprovedCustomerPickerModel.available(
      customers: widget.state.customers.value,
      relationships: widget.state.relationships.value,
      merchantId: widget.merchantId,
    );
    final selected = await showModalBottomSheet<ApprovedCustomerOption>(
      context: context,
      showDragHandle: true,
      backgroundColor: context.colors.card,
      isScrollControlled: true,
      builder: (sheetContext) => _ApprovedCustomerSearch(
        options: options,
      ),
    );
    if (!mounted || selected == null) return;
    field.didChange(selected);
    setState(() {
      _selection = selected;
      _pendingContact = null;
      _currency = selected.customer.primaryCurrency;
    });
  }

  Future<void> _choosePendingContact(
      FormFieldState<ApprovedCustomerOption> field) async {
    if (!_isDebt || widget.merchantId == null ||
        widget.merchantId!.trim().isEmpty) {
      return;
    }
    final contacts = widget.state.merchantContacts.value
        .where((contact) => contact.merchantId == widget.merchantId)
        .toList(growable: false);
    final selected = await showModalBottomSheet<MerchantPendingContact>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.colors.card,
      builder: (_) => _MerchantPendingContactSearch(contacts: contacts),
    );
    if (!mounted || selected == null) return;
    field.didChange(null);
    setState(() {
      _selection = null;
      _pendingContact = selected;
    });
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    if (_isDebt && _pendingContact != null) {
      final contact = _pendingContact!;
      final stillAvailable = widget.merchantId != null &&
          widget.state.merchantContacts.value.any((current) =>
            current.id == contact.id &&
            current.merchantId == widget.merchantId);
      if (!stillAvailable) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('سجل العميل لم يعد متاحاً لهذا التاجر.')));
        return;
      }
      final clean = AuthInputValidation.normalizeDigits(_amount.text)
          .replaceAll('٫', '.').trim();
      try {
        widget.state.addMerchantPendingDebt(MerchantPendingDebt(
          id: 'local-debt-${DateTime.now().microsecondsSinceEpoch}-'
              '${widget.state.merchantPendingDebts.value.length + 1}',
          merchantId: contact.merchantId,
          contactId: contact.id,
          amount: Decimal.parse(clean),
          currency: _currency,
          createdAt: DateTime.now(),
        ));
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('سُجل المبلغ معلقاً في سجل التاجر المحلي. '
              'لم يعتمد العميل الدين، ولا توجد مزامنة دائمة بعد.')));
        Navigator.of(context).pop();
      } on Object catch (_) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('تعذر تسجيل المبلغ المعلق. تحقق من بيانات العميل.')));
      }
      return;
    }
    final eligible = ApprovedCustomerPickerModel.isStillEligible(
      selection: _selection,
      customers: widget.state.customers.value,
      relationships: widget.state.relationships.value,
      merchantId: widget.merchantId,
    );
    if (!eligible) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(
          'لم تعد العلاقة معتمدة أو لا تتوفر هوية تاجر موثقة. '
          'اختر عميلاً مرتبطاً بصورة صحيحة.',
        )),
      );
      return;
    }
    // Never treat a locally completed form as authenticated financial write.
    // Production must call an authorized API with customerId, relationshipId,
    // exact Decimal amount and currency, then await server confirmation.
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text(
        'تم التحقق من بيانات النموذج، لكن لم تُحفظ العملية. '
        'الحفظ الفعلي يحتاج حسابًا موثقًا وخادمًا متصلًا.',
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.state.customers,
        widget.state.relationships,
        widget.state.merchantContacts,
      ]),
      builder: (context, _) => Padding(
        padding: EdgeInsets.fromLTRB(
          18, 8, 18, MediaQuery.viewInsetsOf(context).bottom + 20,
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('تسجيل حركة جديدة', style: TextStyle(
                          color: c.petrol,
                          fontWeight: FontWeight.w900,
                          fontSize: 19,
                        )),
                      ),
                      IconButton(
                        tooltip: 'إغلاق',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(Icons.close_rounded, color: c.muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text('نوع العملية', style: TextStyle(
                    color: c.petrol, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  InputDecorator(
                    decoration: const InputDecoration(isDense: true),
                    child: Text(
                      _isDebt ? 'تسجيل دين جديد (آجل)' : 'إضافة مبلغ (تسديد)',
                      style: TextStyle(color: c.text, fontSize: 13),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('اختر العميل من قائمتك', style: TextStyle(
                    color: c.petrol, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  KeyedSubtree(
                    key: const Key('movement_customer_field'),
                    child: FormField<ApprovedCustomerOption>(
                    key: _pendingContactSelectorKey,
                    validator: (selected) {
                      if (_isDebt && _pendingContact != null) {
                        final exists = widget.merchantId != null &&
                            widget.state.merchantContacts.value.any((c) =>
                              c.id == _pendingContact!.id &&
                              c.merchantId == widget.merchantId);
                        return exists ? null : 'العميل غير متاح لهذا التاجر';
                      }
                      if (selected == null) return 'اختيار العميل مطلوب';
                      if (!ApprovedCustomerPickerModel.isStillEligible(
                        selection: selected,
                        customers: widget.state.customers.value,
                        relationships: widget.state.relationships.value,
                        merchantId: widget.merchantId,
                      )) {
                        return 'العميل غير مرتبط بعلاقة معتمدة حالياً';
                      }
                      return null;
                    },
                    builder: (field) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Material(
                          color: c.card,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            key: const Key('movement_select_customer'),
                            onTap: () => _chooseCustomer(field),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              height: 54,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              decoration: BoxDecoration(
                                border: Border.all(color: field.hasError
                                    ? c.danger : c.cardBorder),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(children: [
                                Icon(Icons.people_outline_rounded,
                                    color: c.petrol, size: 20),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _pendingContact?.name ??
                                      field.value?.customer.name ??
                                        'اختر عميلاً مرتبطاً',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: field.value == null && _pendingContact == null
                                          ? c.muted : c.text,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                Icon(Icons.expand_more_rounded, color: c.muted),
                              ]),
                            ),
                          ),
                        ),
                        if (field.hasError)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                                start: 9, top: 5),
                            child: Text(field.errorText!,
                              style: TextStyle(color: c.danger, fontSize: 11)),
                          ),
                      ],
                    ),
                  ),
                  ),
                  if (_isDebt) ...[
                    const SizedBox(height: 7),
                    OutlinedButton.icon(
                      key: const Key('movement_select_pending_contact'),
                      onPressed: () {
                        final field = _formKey.currentState;
                        // Use the FormField context below to update selection
                        // without creating a verified relationship.
                        final selector = _pendingContactSelectorKey.currentState;
                        if (field != null && selector != null) {
                          _choosePendingContact(selector);
                        }
                      },
                      icon: const Icon(Icons.person_outline_rounded),
                      label: const Text('اختيار عميل غير منضم أو بانتظار الموافقة'),
                    ),
                    if (_pendingContact != null)
                      Text('دين معلق في سجل التاجر، غير معتمد من العميل',
                        style: TextStyle(
                          color: c.pendingText, fontSize: 11)),
                  ],
                  const SizedBox(height: 15),
                  Text('المبلغ والعملة', style: TextStyle(
                    color: c.petrol, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          key: const Key('movement_amount'),
                          controller: _amount,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.right,
                          inputFormatters: [
                            LengthLimitingTextInputFormatter(22),
                          ],
                          decoration: const InputDecoration(
                            hintText: '0.00',
                          ),
                          validator: _validateAmount,
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: DropdownButtonFormField<CurrencyCode>(
                          key: ValueKey('movement_currency_${_selection?.customer.id ?? 'none'}'),
                          value: _currency,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            contentPadding: EdgeInsets.symmetric(
                                horizontal: 9, vertical: 14),
                          ),
                          items: [
                            for (final currency in CurrencyCode.values)
                              DropdownMenuItem(
                                value: currency,
                                child: Text(FinanceDisplay.currencyCode(currency),
                                  style: const TextStyle(fontSize: 12)),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _currency = value);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: c.pale,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Text(
                      _isDebt
                          ? 'الدين يزيد المديونية بعد موافقة الطرفين فقط.'
                          : 'للعميل المرتبط، يخفض المبلغ المستلم المديونية بعد تأكيد الخادم، '
                              'وقد يصبح الرصيد دائناً للعميل.',
                      style: TextStyle(
                        color: c.petrol, fontSize: 11, height: 1.5,
                      ),
                    ),
                  ),
                  const SizedBox(height: 15),
                  FilledButton(
                    key: const Key('movement_save'),
                    onPressed: _submit,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(49),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                    child: const Text('حفظ العملية', style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                    )),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ApprovedCustomerSearch extends StatefulWidget {
  const _ApprovedCustomerSearch({required this.options});

  final List<ApprovedCustomerOption> options;

  @override
  State<_ApprovedCustomerSearch> createState() => _ApprovedCustomerSearchState();
}

class _ApprovedCustomerSearchState extends State<_ApprovedCustomerSearch> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final query = MovementQuery.normalizeSearch(
        AuthInputValidation.normalizeDigits(_search.text));
    final filtered = widget.options.where((item) {
      final name = MovementQuery.normalizeSearch(item.customer.name);
      final phone = MovementQuery.normalizeSearch(
          AuthInputValidation.normalizeDigits(item.customer.phone));
      return query.isEmpty ||
          name.contains(query) ||
          phone.contains(query);
    }).toList();
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16, 9, 16, MediaQuery.viewInsetsOf(context).bottom + 15,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .52,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('اختيار عميل', style: TextStyle(
                color: c.petrol, fontWeight: FontWeight.w900,
                fontSize: 18,
              )),
              const SizedBox(height: 4),
              Text('العملاء المرتبطون والمعتمدون فقط',
                  style: TextStyle(color: c.muted, fontSize: 11)),
              const SizedBox(height: 10),
              TextField(
                key: const Key('customer_picker_search'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'بحث بالاسم أو رقم الجوال',
                  prefixIcon: Icon(Icons.search_rounded, color: c.muted),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: filtered.isEmpty
                    ? Center(child: Text(
                        'لا يوجد عملاء مرتبطون مطابقون للبحث. '
                        'يجب اعتماد الارتباط أولاً.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: c.muted, fontSize: 12),
                      ))
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (context, index) =>
                            Divider(color: c.cardBorder, height: 1),
                        itemBuilder: (context, index) {
                          final option = filtered[index];
                          return ListTile(
                            key: Key('picker_customer_${option.customer.id}'),
                            leading: CircleAvatar(
                              backgroundColor: c.pale,
                              child: Icon(Icons.person_rounded,
                                  color: c.petrol),
                            ),
                            title: Text(option.customer.name,
                                style: TextStyle(color: c.text,
                                    fontWeight: FontWeight.w800)),
                            subtitle: Text(option.customer.phone,
                                textDirection: TextDirection.ltr,
                                style: TextStyle(color: c.muted,
                                    fontSize: 11)),
                            trailing: Icon(Icons.chevron_left_rounded,
                                color: c.petrol),
                            onTap: () =>
                                Navigator.of(context).pop(option),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MerchantPendingContactSearch extends StatefulWidget {
  const _MerchantPendingContactSearch({required this.contacts});
  final List<MerchantPendingContact> contacts;

  @override
  State<_MerchantPendingContactSearch> createState() =>
      _MerchantPendingContactSearchState();
}

class _MerchantPendingContactSearchState
    extends State<_MerchantPendingContactSearch> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final query = MovementQuery.normalizeSearch(
      AuthInputValidation.normalizeDigits(_search.text));
    final rows = widget.contacts.where((contact) =>
        query.isEmpty ||
        MovementQuery.normalizeSearch(contact.name).contains(query) ||
        MovementQuery.normalizeSearch(contact.phone).contains(query))
        .toList();
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16, 9, 16, MediaQuery.viewInsetsOf(context).bottom + 12),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .53,
          child: Column(children: [
            Text('عملاء غير منضمين إلى التطبيق',
              style: TextStyle(color: c.petrol,
                fontWeight: FontWeight.w900, fontSize: 16)),
            const SizedBox(height: 9),
            TextField(
              key: const Key('pending_contact_search'),
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'ابحث بالاسم أو الهاتف',
                prefixIcon: Icon(Icons.search_rounded)),
            ),
            const SizedBox(height: 7),
            Expanded(child: rows.isEmpty
                ? Center(child: Text('لا يوجد عميل مطابق في سجلك. '
                    'أضفه أولاً من زر إضافة عميل.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c.muted, fontSize: 12)))
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (ctx, index) {
                      final item = rows[index];
                      return ListTile(
                        key: Key('pending_contact_${item.id}'),
                        title: Text(item.name),
                        subtitle: Text(item.phone,
                          textDirection: TextDirection.ltr),
                        trailing: const Text('بانتظار الانضمام'),
                        onTap: () => Navigator.of(ctx).pop(item),
                      );
                    },
                  )),
          ]),
        ),
      ),
    );
  }
}
