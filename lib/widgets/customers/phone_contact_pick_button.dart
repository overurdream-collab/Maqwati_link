import 'package:flutter/material.dart';

import '../../services/customer_contact_code.dart';
import '../../services/phone_contact_picker.dart';

class PhoneContactPickButton extends StatefulWidget {
  const PhoneContactPickButton({
    super.key,
    required this.onPick,
    this.enabled = true,
  });
  final ValueChanged<PickedPhoneContact> onPick;
  final bool enabled;

  @override
  State<PhoneContactPickButton> createState() => _PhoneContactPickButtonState();
}

class _PhoneContactPickButtonState extends State<PhoneContactPickButton> {
  bool _picking = false;
  String? _issue;

  Future<void> _pick() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _picking = true;
      _issue = null;
    });
    try {
      final contact = await PhoneContactPicker.pick();
      if (!mounted || !widget.enabled || contact == null) return;
      final normalized = normalizeCustomerContactPhone(contact.phone);
      if (normalized == null) {
        setState(() => _issue =
            'الرقم المختار غير مكتمل. اختر جوالاً يمنيًا أو رقمًا بالمفتاح الدولي.');
      } else {
        widget
            .onPick(PickedPhoneContact(phone: normalized, name: contact.name));
      }
    } on Exception {
      if (mounted) {
        setState(() => _issue =
            'تعذر فتح جهات الاتصال أو قراءة الرقم. يمكنك إدخاله يدويًا.');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!PhoneContactPicker.isAvailable) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          key: const Key('contact_pick_from_phone'),
          onPressed: _picking || !widget.enabled ? null : _pick,
          icon: const Icon(Icons.contact_phone_outlined),
          label: Text(
              _picking ? 'جارٍ اختيار الرقم' : 'البحث في جهات اتصال الهاتف'),
        ),
        if (_issue != null)
          Semantics(
            liveRegion: true,
            child: Text(_issue!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
      ],
    );
  }
}
