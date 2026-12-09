import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../maqwati_navigation.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Do not load the web scanner, which needs JavaScript from a CDN by default.
/// The Android scanner decodes in memory using the app-bundled ML Kit model.
bool get customerQrScannerSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// A valid, non-empty code, an empty string when manual entry was explicitly
/// requested, or null when closed or unsupported.
Future<String?> showCustomerQrScanner(
  BuildContext context, {
  required bool Function(String) accepts,
}) {
  if (!customerQrScannerSupported) return Future<String?>.value();
  return Navigator.of(context).push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => CustomerQrScanner(accepts: accepts),
    ),
  );
}

typedef _PreviewBuilder = Widget Function(
  ValueChanged<Iterable<String?>> onCodes,
);

class CustomerQrScanner extends StatefulWidget {
  const CustomerQrScanner({
    super.key,
    required this.accepts,
    @visibleForTesting this.previewBuilder,
  });

  /// Validate without a save or network call. The caller still presents a
  /// review/confirmation form for the successfully decoded customer.
  final bool Function(String) accepts;
  final _PreviewBuilder? previewBuilder;

  @override
  State<CustomerQrScanner> createState() => _CustomerQrScannerState();
}

class _CustomerQrScannerState extends State<CustomerQrScanner> {
  bool _finished = false;
  bool _invalidCode = false;
  bool _readError = false;

  void _onCodes(Iterable<String?> rawCodes) {
    if (!mounted || _finished || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }

    var sawInvalidCode = false;
    for (final raw in rawCodes) {
      if (raw == null || raw.isEmpty) continue;
      if (raw.length > 4096 || !widget.accepts(raw)) {
        sawInvalidCode = true;
        continue;
      }
      // A frame can contain several QR codes or be followed by repeated frames.
      // Accept exactly one and remove the preview, letting the camera widget
      // stop and dispose its own controller and lifecycle observer.
      setState(() => _finished = true);
      Navigator.of(context).pop(raw);
      return;
    }

    if (sawInvalidCode && !_invalidCode) {
      setState(() => _invalidCode = true);
    }
  }

  Widget _camera(BuildContext context) {
    final preview = widget.previewBuilder;
    if (preview != null) return preview(_onCodes);

    return MobileScanner(
      onDetect: (capture) => _onCodes(
        capture.barcodes
            .where((code) => code.format == BarcodeFormat.qrCode)
            .map((code) => code.rawValue),
      ),
      onDetectError: (_, __) {
        if (mounted && !_finished && !_readError) {
          setState(() => _readError = true);
        }
      },
      placeholderBuilder: (_) => const ColoredBox(
        color: Colors.black,
        child: Center(child: CircularProgressIndicator()),
      ),
      errorBuilder: (context, error) => ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainer,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              switch (error.errorCode) {
                MobileScannerErrorCode.permissionDenied =>
                  'إذن الكاميرا غير متاح. فعّله من إعدادات التطبيق أو أدخل رقم الهاتف يدويًا.',
                MobileScannerErrorCode.unsupported =>
                  'ما في كاميرا متاحة للمسح على هذا الجهاز. أدخل رقم الهاتف يدويًا.',
                _ =>
                  'تعذّر تشغيل الكاميرا. جرّب إغلاق التطبيقات الأخرى أو أدخل رقم الهاتف يدويًا.',
              },
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: MaqwatiAppBar(title: const Text('مسح كود العميل')),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Expanded(
                child: _finished
                    ? const ColoredBox(color: Colors.black)
                    : _camera(context),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Text(
                  _invalidCode
                      ? 'هذا ليس كود عميل صالحًا في مقوتي لينك.'
                      : _readError
                          ? 'تعذّرت قراءة الكود. جرّب مرة ثانية أو أدخل رقم الهاتف يدويًا.'
                          : 'وجّه الكاميرا نحو رمز QR لإضافة عميل، ثم راجع البيانات.',
                  textAlign: TextAlign.center,
                  key: const Key('customer_qr_scanner_hint'),
                ),
              ),
              TextButton(
                key: const Key('customer_qr_scanner_manual'),
                onPressed: () {
                  if (_finished) return;
                  setState(() => _finished = true);
                  Navigator.of(context).pop('');
                },
                child: const Text('إدخال رقم الهاتف يدويًا'),
              ),
            ],
          ),
        ),
      );
}
