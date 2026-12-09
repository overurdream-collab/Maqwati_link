import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../services/customer_contact_code.dart';

Future<void> showMyCustomerContactQr(
  BuildContext context,
  Future<String> Function() loadPhone,
) =>
    showDialog<void>(
      context: context,
      builder: (_) => _CustomerContactQrDialog(loadPhone: loadPhone),
    );

class _CustomerContactQrDialog extends StatefulWidget {
  const _CustomerContactQrDialog({required this.loadPhone});
  final Future<String> Function() loadPhone;

  @override
  State<_CustomerContactQrDialog> createState() =>
      _CustomerContactQrDialogState();
}

class _CustomerContactQrDialogState extends State<_CustomerContactQrDialog> {
  late Future<String?> _payload = _load();

  Future<String?> _load() async =>
      CustomerContactCode.build(await widget.loadPhone());

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('كود رقمي للتاجر'),
        scrollable: true,
        content: FutureBuilder<String?>(
          future: _payload,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data;
            if (snapshot.hasError || data == null) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                      'رقم الحساب الموثق غير متاح الآن. اتصل بالخادم وأعد المحاولة، أو أعطِ رقمك للتاجر يدويًا.'),
                  TextButton(
                    onPressed: () => setState(() => _payload = _load()),
                    child: const Text('إعادة المحاولة'),
                  ),
                ],
              );
            }
            final qrSize = (MediaQuery.sizeOf(context).width - 150)
                .clamp(104.0, 176.0)
                .toDouble();
            return Column(mainAxisSize: MainAxisSize.min, children: [
              const Text(
                  'اعرض الكود للتاجر الذي تريد مشاركة رقمك معه فقط. مسحه لا يوافق على الارتباط ولا يعتمد أي مبلغ.'),
              const SizedBox(height: 12),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(12),
                child: SizedBox.square(
                  dimension: qrSize,
                  child: QrImageView(
                    key: const Key('customer_own_contact_qr'),
                    data: data,
                    size: qrSize,
                    padding: const EdgeInsets.all(6),
                    semanticsLabel: 'رمز رقم حسابك، للمشاركة مع التاجر فقط',
                  ),
                ),
              ),
            ]);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إغلاق'),
          ),
        ],
      );
}
