import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/widgets/customers/customer_contact_qr_dialog.dart';
import 'package:qat_link/widgets/customers/merchant_add_contact_dialog.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../screens/fin08_merchant_book_screen_test.dart'
    show MerchantGatewayFake;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const picker = MethodChannel('com.maqwati.qat_link/phone_contact');
  final mock =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    mock.setMockMethodCallHandler(picker, null);
  });

  testWidgets(
      'picker selects one phone without submitting or overwriting a typed name',
      (tester) async {
    final gateway = MerchantGatewayFake();
    mock.setMockMethodCallHandler(picker, (call) async {
      expect(call.method, 'pick');
      return {'name': 'اسم الجوال', 'phone': '٧٧٠ ١٢٣ ٤٥٦'};
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: MerchantAddContactDialog(gateway: gateway),
    )));
    await tester.enterText(
        find.byKey(const Key('fin08_contact_name')), 'اسم اختاره التاجر');
    await tester.tap(find.byKey(const Key('contact_pick_from_phone')));
    await tester.pumpAndSettle();
    expect(find.text('+967770123456'), findsOneWidget);
    expect(find.text('اسم اختاره التاجر'), findsOneWidget);
    expect(find.text('اسم الجوال'), findsNothing);
    expect(gateway.lastContactPhone, isNull);
    await tester.tap(find.byKey(const Key('fin08_save_contact')));
    await tester.pumpAndSettle();
    expect(gateway.lastContactPhone, '+967770123456');
    expect(gateway.lastContactName, 'اسم اختاره التاجر');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('prefilled QR is editable and never saves only from scanning',
      (tester) async {
    final gateway = MerchantGatewayFake();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: MerchantAddContactDialog(
          gateway: gateway, initialPhone: '+967770123456'),
    )));
    expect(find.text('+967770123456'), findsOneWidget);
    expect(gateway.lastContactPhone, isNull);
    await tester.tap(find.byKey(const Key('fin08_save_contact')));
    await tester.pumpAndSettle();
    expect(find.text('أدخل اسم العميل'), findsOneWidget);
    expect(gateway.lastContactPhone, isNull);
  });

  testWidgets('customer code is shown only after explicit opening',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
      builder: (context) => TextButton(
          onPressed: () {
            showMyCustomerContactQr(context, () async {
              calls++;
              return '+967770123456';
            });
          },
          child: const Text('open')),
    ))));
    expect(calls, 0);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    final qr = tester
        .widget<QrImageView>(find.byKey(const Key('customer_own_contact_qr')));
    expect(qr.semanticsLabel, contains('رمز رقم حسابك'));
  });
}
