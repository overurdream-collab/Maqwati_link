import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

/// Keep generation, saving and sharing separate from the printing service.
/// Android uses the document picker, with no storage permission or upload.
abstract final class ReportPdfOutput {
  static const _channel = MethodChannel('com.maqwati.qat_link/report_pdf');

  static Future<bool> save(Uint8List bytes, String filename) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return await _channel.invokeMethod<bool>(
            'save',
            {'bytes': bytes, 'name': filename},
          ) ??
          false;
    }
    // Printing's Web implementation downloads a Blob without loading PDF.js.
    return Printing.sharePdf(bytes: bytes, filename: filename);
  }

  static Future<bool> share(Uint8List bytes, String filename) =>
      Printing.sharePdf(bytes: bytes, filename: filename);
}
