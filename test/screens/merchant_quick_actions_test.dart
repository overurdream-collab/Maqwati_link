import 'package:flutter/foundation.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/screens/merchant_app_shell.dart';
import 'package:qat_link/screens/customers_screen.dart';
import 'package:qat_link/screens/fin08_merchant_book_screen.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/widgets/quick_actions/quick_actions_sheet.dart';
import 'fin08_merchant_book_screen_test.dart' show MerchantGatewayFake;

class _NoHardware extends MobileScannerPlatform {
  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async =>
      throw const MobileScannerException(
          errorCode: MobileScannerErrorCode.unsupported);
  @override
  Future<void> stop() async {}
}

void main() {
  Future<void> open(WidgetTester tester, MerchantGatewayFake gateway) async {
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Directionality(
            textDirection: TextDirection.rtl,
            child: MerchantAppShell(
                isDark: false,
                onToggleTheme: () {},
                readOnly: true,
                merchantId: 'merchant-1',
                gateway: gateway))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إضافة سريعة'));
    await tester.pumpAndSettle();
    expect(find.byType(QuickActionsSheet), findsOneWidget);
  }

  testWidgets('plus shows an RTL glass sheet only a quarter of a typical phone',
      (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = MerchantGatewayFake();
    await open(tester, gateway);
    final glass = find.byKey(const Key('quick_add_glass_surface'));
    expect(tester.getSize(glass).height, inInclusiveRange(175, 210));
    final nav = find.byKey(const Key('workspace_bottom_visibility'));
    final navTop = tester.getTopLeft(nav).dy;
    expect(navTop - tester.getRect(glass).bottom, inInclusiveRange(7.5, 8.5));
    expect(find.byKey(const Key('merchant_nav_3')).hitTestable(), findsOneWidget);
    expect(find.descendant(of: glass, matching: find.byType(BackdropFilter)),
        findsOneWidget);
    final first = find.byKey(const Key('quick_action_addCustomer'));
    final second = find.byKey(const Key('quick_action_scanCustomerCode'));
    expect(
        tester.getCenter(first).dx, greaterThan(tester.getCenter(second).dx));
    expect(tester.getCenter(first).dy, tester.getCenter(second).dy);
    await tester.tap(find.byTooltip('إغلاق'));
    await tester.pumpAndSettle();
    expect(glass, findsNothing);
    expect(gateway.lastContactName, isNull);
    expect(gateway.attempts, 0);
  });

  testWidgets('bottom tabs and system back can dismiss quick add', (tester) async {
    final gateway = MerchantGatewayFake();
    await open(tester, gateway);

    final nav = find.byKey(const Key('merchant_nav_3'));
    await tester.tap(nav.hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(QuickActionsSheet), findsNothing);
    expect(find.byType(MerchantCustomersTab), findsOneWidget);

    await tester.tap(find.byTooltip('إضافة سريعة'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(QuickActionsSheet), findsNothing);
    expect(find.byType(MerchantCustomersTab), findsOneWidget);

    await tester.tap(find.byTooltip('إضافة سريعة'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إضافة سريعة'));
    await tester.pumpAndSettle();
    expect(find.byType(QuickActionsSheet), findsNothing);
    expect(gateway.attempts, 0);
  });

  testWidgets(
      'record debt opens the selected customer workflow without posting',
      (tester) async {
    final gateway = MerchantGatewayFake();
    await open(tester, gateway);
    await tester.tap(find.byKey(const Key('quick_action_addDebt')));
    await tester.pumpAndSettle();
    expect(find.textContaining('اختر العميل'), findsOneWidget);
    expect(find.byType(Fin08MerchantBookScreen), findsNothing);
    await tester.enterText(find.byKey(const Key('quick_contact_search')), '771234567');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(gateway.lastContactSearch, '771234567');
    await tester.tap(find.byKey(const Key('quick_contact_contact-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fin08_claim_amount')), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.text('أرصدة المتجر'), findsOneWidget);
    expect(find.byType(Fin08MerchantBookScreen), findsNothing);
    expect(gateway.attempts, 0);
  });

  testWidgets(
      'verified plus opens four actions; payment selection opens payment form without writing',
      (tester) async {
    final gateway = MerchantGatewayFake();
    await open(tester, gateway);
    await tester.tap(find.byKey(const Key('quick_action_addAmount')));
    await tester.pumpAndSettle();
    expect(find.text('اختر العميل لاستلام مبلغ'), findsOneWidget);
    await tester.tap(find.byKey(const Key('quick_contact_contact-1')));
    await tester.pumpAndSettle();
    expect(find.text('تسجيل دفعة مستلمة — عميل التاجر'), findsOneWidget);
    expect(find.byKey(const Key('fin08_save_claim')), findsOneWidget);
    expect(gateway.attempts, 0);
  });

  testWidgets('verified new customer opens server contact form',
      (tester) async {
    final gateway = MerchantGatewayFake();
    await open(tester, gateway);
    await tester.tap(find.byKey(const Key('quick_action_addCustomer')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fin08_contact_name')), findsOneWidget);
    expect(find.byKey(const Key('fin08_save_contact')), findsOneWidget);
    expect(find.byType(Fin08MerchantBookScreen), findsNothing);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.text('أرصدة المتجر'), findsOneWidget);
    expect(gateway.lastContactName, isNull);
  });

  testWidgets(
      'unsupported-platform QR shortcut can close or continue to manual server entry without adding a relationship',
      (tester) async {
    final gateway = MerchantGatewayFake();
    await open(tester, gateway);
    await tester.tap(find.byKey(const Key('quick_action_scanCustomerCode')));
    await tester.pumpAndSettle();
    expect(find.textContaining('متاح في نسخة Android'), findsOneWidget);
    expect(gateway.lastContactName, isNull);
    await tester.tap(find.text('تسجيل العميل يدويًا'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fin08_contact_phone')), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
      'Android QR flow reviews the phone before creating a private contact',
      (tester) async {
    final gateway = MerchantGatewayFake();
    final oldPlatform = MobileScannerPlatform.instance;
    MobileScannerPlatform.instance = _NoHardware();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      MobileScannerPlatform.instance = oldPlatform;
      debugDefaultTargetPlatformOverride = null;
    });
    await open(tester, gateway);
    await tester.tap(find.byKey(const Key('quick_action_scanCustomerCode')));
    await tester.pumpAndSettle();
    final scanner = tester.widget<MobileScanner>(find.byType(MobileScanner));
    scanner.onDetect!(const BarcodeCapture(barcodes: [
      Barcode(format: BarcodeFormat.qrCode, rawValue: 'https://example.test'),
    ]));
    await tester.pumpAndSettle();
    expect(find.text('هذا ليس كود عميل صالحًا في مقوتي لينك.'), findsOneWidget);
    expect(gateway.lastContactPhone, isNull);
    scanner.onDetect!(const BarcodeCapture(barcodes: [
      Barcode(
          format: BarcodeFormat.qrCode,
          rawValue: 'maqwati:contact:v1:+967770123456'),
    ]));
    await tester.pumpAndSettle();
    expect(find.text('+967770123456'), findsOneWidget);
    expect(gateway.lastContactPhone, isNull);
    await tester.enterText(
        find.byKey(const Key('fin08_contact_name')), 'عميل مسح تجريبي');
    await tester.tap(find.byKey(const Key('fin08_save_contact')));
    await tester.pumpAndSettle();
    expect(gateway.lastContactPhone, '+967770123456');
    expect(gateway.lastContactName, 'عميل مسح تجريبي');
  });
}
