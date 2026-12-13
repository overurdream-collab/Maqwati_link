import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

typedef InviteLauncher = Future<bool> Function(Uri uri);

Uri? customerDownloadUri(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.host.isEmpty ||
      !uri.host.contains('.') ||
      uri.host == 'localhost' ||
      uri.hasFragment ||
      uri.host.endsWith('.trycloudflare.com') ||
      uri.host.endsWith('.local') ||
      RegExp(r'^[0-9.]+$').hasMatch(uri.host)) {
    return null;
  }
  return uri;
}

Future<bool> _openInvite(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

class CustomerDownloadInviteDialog extends StatefulWidget {
  const CustomerDownloadInviteDialog({
    super.key,
    required this.phone,
    required this.confirmedUnregistered,
    required this.onDone,
    this.downloadLink = const String.fromEnvironment('MAQWATI_DOWNLOAD_URL'),
    this.launcher = _openInvite,
  });

  final String phone;
  final bool confirmedUnregistered;
  final VoidCallback onDone;
  final String downloadLink;
  final InviteLauncher launcher;

  @override
  State<CustomerDownloadInviteDialog> createState() =>
      _CustomerDownloadInviteDialogState();
}

class _CustomerDownloadInviteDialogState
    extends State<CustomerDownloadInviteDialog> {
  String? _failure;
  bool _opening = false;

  Future<void> _compose(Uri download, {required bool sms}) async {
    if (_opening) return;
    final text = 'حمّل تطبيق مقوتي لينك لمتابعة طلب ارتباطك: $download';
    final uri = sms
        ? Uri.parse('sms:${widget.phone}?body=${Uri.encodeComponent(text)}')
        : Uri.https('wa.me', '/${widget.phone.substring(1)}', {'text': text});
    setState(() {
      _opening = true;
      _failure = null;
    });
    var opened = false;
    try {
      opened = await widget.launcher(uri);
    } on Exception {
      // Do not imply the invitation was sent or change financial state.
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          if (!opened)
            _failure = sms ? 'تعذر فتح الرسائل.' : 'تعذر فتح واتساب.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = customerDownloadUri(widget.downloadLink);
    return AlertDialog(
      scrollable: true,
      title: const Text('دعوة العميل لتحميل مقوتي'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.confirmedUnregistered
                ? 'حُفظ العميل في سجلك. لا يوجد حساب موثّق بهذا الرقم. يمكنك دعوته لتحميل التطبيق.'
                : 'حُفظ العميل محليًا. لم يتم التحقق من تسجيله في التطبيق.',
          ),
          const SizedBox(height: 12),
          if (link != null) ...[
            const Text('أرسل الرابط أو اعرض الرمز للعميل ليمسحه من هاتفه.'),
            const SizedBox(height: 8),
            Center(
              child: SizedBox.square(
                dimension: 125,
                child: QrImageView(
                  key: const Key('customer_download_qr'),
                  data: link.toString(),
                  size: 125,
                  backgroundColor: Colors.white,
                  semanticsLabel: 'رمز رابط تحميل مقوتي لينك',
                ),
              ),
            ),
          ] else
            const Text('رابط التحميل الرسمي غير متاح في هذه النسخة.'),
          if (_failure != null)
            Semantics(liveRegion: true, child: Text(_failure!)),
        ],
      ),
      actions: [
        TextButton(onPressed: widget.onDone, child: const Text('تم')),
        if (link != null) ...[
          TextButton.icon(
            key: const Key('customer_invite_whatsapp'),
            onPressed: _opening ? null : () => _compose(link, sms: false),
            icon: const Icon(Icons.chat_outlined),
            label: const Text('واتساب'),
          ),
          TextButton.icon(
            key: const Key('customer_invite_sms'),
            onPressed: _opening ? null : () => _compose(link, sms: true),
            icon: const Icon(Icons.sms_outlined),
            label: const Text('رسالة نصية'),
          ),
        ],
      ],
    );
  }
}
