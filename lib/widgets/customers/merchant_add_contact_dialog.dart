import 'package:flutter/material.dart';

import '../../services/customer_contact_code.dart';
import '../../services/fin08_api_client.dart';
import 'phone_contact_pick_button.dart';
import 'customer_download_invite_dialog.dart';

class MerchantAddContactDialog extends StatefulWidget {
  const MerchantAddContactDialog({
    super.key,
    required this.gateway,
    this.initialPhone,
    this.downloadLink = const String.fromEnvironment('MAQWATI_DOWNLOAD_URL'),
  });
  final Fin08ClaimsGateway gateway;
  final String? initialPhone;
  final String downloadLink;

  @override
  State<MerchantAddContactDialog> createState() =>
      _MerchantAddContactDialogState();
}

class _MerchantAddContactDialogState extends State<MerchantAddContactDialog> {
  final _name = TextEditingController();
  late final _phone = TextEditingController(text: widget.initialPhone);
  final _form = GlobalKey<FormState>();
  bool _saving = false;
  String? _failure;
  String? _savedPhone;
  bool _confirmedUnregistered = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final phone = normalizeCustomerContactPhone(_phone.text)!;
    final name = _name.text.trim();
    setState(() {
      _failure = null;
      _saving = true;
    });
    try {
      final contact = await widget.gateway.createMerchantContact(
        name: name,
        phone: phone,
      );
      if (!mounted) return;
      if (contact.hasVerifiedAppAccount == false || contact.localQueued) {
        setState(() {
          _saving = false;
          _savedPhone = phone;
          _confirmedUnregistered = contact.hasVerifiedAppAccount == false;
        });
        return;
      }
      Navigator.pop(context, true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _failure = error is Fin08ApiError
            ? error.message
            : 'تعذر الاتصال بالخادم. لم نؤكد حفظ بيانات العميل.';
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_savedPhone case final phone?) {
      return PopScope(
        canPop: false,
        child: CustomerDownloadInviteDialog(
          phone: phone,
          downloadLink: widget.downloadLink,
          confirmedUnregistered: _confirmedUnregistered,
          onDone: () => Navigator.pop(context, true),
        ),
      );
    }
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('إضافة عميل إلى سجل التاجر'),
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('جهة اتصال خاصة، وليست حساباً أو مديونية معتمدة.'),
              if (widget.initialPhone != null)
                const Text('قُرئ الرقم من الكود. راجعه وأدخل الاسم قبل الحفظ.'),
              TextFormField(
                key: const Key('fin08_contact_name'),
                controller: _name,
                enabled: !_saving,
                validator: (value) =>
                    (value ?? '').trim().isEmpty ? 'أدخل اسم العميل' : null,
                decoration: const InputDecoration(labelText: 'اسم العميل'),
              ),
              TextFormField(
                key: const Key('fin08_contact_phone'),
                controller: _phone,
                enabled: !_saving,
                keyboardType: TextInputType.phone,
                validator: (value) =>
                    normalizeCustomerContactPhone(value ?? '') == null
                        ? 'أدخل رقم جوال يمني أو رقمًا بالمفتاح الدولي.'
                        : null,
                decoration: const InputDecoration(labelText: 'رقم الجوال'),
              ),
              PhoneContactPickButton(
                enabled: !_saving,
                onPick: (selected) {
                  _phone.text = selected.phone;
                  if (_name.text.trim().isEmpty && selected.name != null) {
                    _name.text = selected.name!;
                  }
                },
              ),
              if (_failure != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _failure!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            key: const Key('fin08_save_contact'),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'جارٍ الحفظ' : 'حفظ العميل'),
          ),
        ],
      ),
    );
  }
}
