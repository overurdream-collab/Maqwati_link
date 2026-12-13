import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/customer_contact_code.dart';
import 'customer_download_invite_dialog.dart';

/// Merchant-only status. Reading a contact never sends a message or a request.
class CustomerInviteBanner extends StatelessWidget {
  const CustomerInviteBanner({
    super.key,
    required this.phone,
    required this.registrationChecked,
  });

  final String phone;
  final bool registrationChecked;

  Future<void> _dial(BuildContext context, String number) async {
    var opened = false;
    try {
      opened = await launchUrl(Uri(scheme: 'tel', path: number),
          mode: LaunchMode.externalApplication);
    } on Exception {
      // The browser or device may not have a dialer.
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('تعذر فتح تطبيق الاتصال.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final number = normalizeCustomerContactPhone(phone);
    final colors = Theme.of(context).colorScheme;
    final tint = registrationChecked ? colors.error : colors.secondary;
    return Container(
      key: const Key('customer_invite_status'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.08),
        border: Border.all(color: tint.withValues(alpha: 0.45)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            registrationChecked
                ? 'العميل لم يسجّل في مقوتي بهذا الرقم حتى الآن'
                : 'لم يتم التحقق من تسجيل العميل بعد',
            style: TextStyle(fontWeight: FontWeight.w800, color: tint),
          ),
          if (number != null)
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  key: const Key('customer_details_invite'),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (dialogContext) => CustomerDownloadInviteDialog(
                      phone: number,
                      confirmedUnregistered: registrationChecked,
                      onDone: () => Navigator.of(dialogContext).pop(),
                    ),
                  ),
                  icon: const Icon(Icons.person_add_alt_outlined),
                  label: const Text('ادعُه لتحميل التطبيق'),
                ),
                TextButton.icon(
                  key: const Key('customer_details_call'),
                  onPressed: () => _dial(context, number),
                  icon: const Icon(Icons.phone_outlined),
                  label: const Text('تواصل معه'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
