import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/services/report_pdf_output.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.maqwati.qat_link/report_pdf');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('save sends the PDF to the Android document picker channel', () async {
    final bytes = Uint8List.fromList([37, 80, 68, 70, 45]);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'save');
      expect(call.arguments['name'], 'maqwati_2026-12-09.pdf');
      expect(call.arguments['bytes'], bytes);
      return true;
    });
    expect(await ReportPdfOutput.save(bytes, 'maqwati_2026-12-09.pdf'), true);
  });

  test('a cancelled save is not treated as a saved report', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    expect(await ReportPdfOutput.save(Uint8List(5), 'test.pdf'), false);
  });

  test('a failed write is surfaced and never silently shared', () async {
    messenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'write_failed'));
    await expectLater(
      ReportPdfOutput.save(Uint8List(5), 'test.pdf'),
      throwsA(isA<PlatformException>()),
    );
  });
}
