import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qat_link/widgets/quick_actions/customer_qr_scanner.dart';

class _UnavailableCamera extends MobileScannerPlatform {
  _UnavailableCamera(this.errorCode);

  final MobileScannerErrorCode errorCode;

  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    throw MobileScannerException(errorCode: errorCode);
  }

  @override
  Future<void> stop() async {}
}

void main() {
  testWidgets('holds unrelated QR, accepts one valid customer QR',
      (tester) async {
    late ValueChanged<Iterable<String?>> capture;
    String? returned;
    var opened = false;
    var validationCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              returned = await Navigator.of(context).push<String>(
                MaterialPageRoute(
                  builder: (_) => CustomerQrScanner(
                    accepts: (value) {
                      validationCalls++;
                      return value == 'test-customer-code';
                    },
                    previewBuilder: (onCodes) {
                      capture = onCodes;
                      return const ColoredBox(color: Colors.black);
                    },
                  ),
                ),
              );
              opened = true;
            },
            child: const Text('افتح الكاميرا'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('افتح الكاميرا'));
    await tester.pumpAndSettle();
    capture(['', null, List.filled(4097, 'A').join(), 'https://example.test']);
    await tester.pump();
    expect(find.text('هذا ليس كود عميل صالحًا في مقوتي لينك.'), findsOneWidget);
    expect(validationCalls, 1);
    expect(opened, false);

    capture(['test-customer-code', 'second-code']);
    capture(['second-frame-with-more-data']);
    await tester.pumpAndSettle();
    expect(validationCalls, 2);
    expect(opened, true);
    expect(returned, 'test-customer-code');
    expect(find.byType(CustomerQrScanner), findsNothing);
  });

  testWidgets('explicit manual entry is distinct from cancellation',
      (tester) async {
    const sentinel = 'not returned';
    String? returned = sentinel;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              returned = await Navigator.of(context).push<String>(
                MaterialPageRoute(
                  builder: (_) => CustomerQrScanner(
                    accepts: (_) => false,
                    previewBuilder: (_) =>
                        const ColoredBox(color: Colors.black),
                  ),
                ),
              );
            },
            child: const Text('افتح الكاميرا'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('افتح الكاميرا'));
    await tester.pumpAndSettle();
    expect(returned, sentinel);
    await tester.tap(find.byKey(const Key('customer_qr_scanner_manual')));
    await tester.pumpAndSettle();
    expect(returned, '');

    await tester.tap(find.text('افتح الكاميرا'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('رجوع'));
    await tester.pumpAndSettle();
    expect(returned, isNull);
  });

  for (final (errorCode, expectedMessage) in [
    (MobileScannerErrorCode.permissionDenied, 'إذن الكاميرا غير متاح'),
    (MobileScannerErrorCode.unsupported, 'ما في كاميرا متاحة للمسح'),
  ]) {
    testWidgets('real scanner widget exposes manual fallback on $errorCode',
        (tester) async {
      final original = MobileScannerPlatform.instance;
      MobileScannerPlatform.instance = _UnavailableCamera(errorCode);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        MobileScannerPlatform.instance = original;
        debugDefaultTargetPlatformOverride = null;
      });
      String? returned;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                  onPressed: () async {
                    returned = await showCustomerQrScanner(context,
                        accepts: (_) => false);
                  },
                  child: const Text('افتح الكاميرا'),
                )),
      ));
      await tester.tap(find.text('افتح الكاميرا'));
      await tester.pumpAndSettle();
      expect(find.textContaining(expectedMessage), findsOneWidget);
      await tester.tap(find.byKey(const Key('customer_qr_scanner_manual')));
      await tester.pumpAndSettle();
      expect(returned, '');
    });
  }

  test('only Android exposes app-bundled camera scanning', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(customerQrScannerSupported, false);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(customerQrScannerSupported, true);
  });
}
