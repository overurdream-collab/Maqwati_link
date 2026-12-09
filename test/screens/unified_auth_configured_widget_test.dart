import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/main.dart';
import 'package:qat_link/services/maqwati_api_config.dart';
import 'package:qat_link/screens/fin25_otp_screen.dart';
import 'package:qat_link/theme/premium_tokens.dart';

/// Run ONLY with --dart-define=MAQWATI_API_BASE_URL=https://api.example.test
void main() {
  test('one approved HTTPS origin is shared across FIN25 and Identity', () {
    expect(MaqwatiApiConfig.origin, Uri.parse('https://api.example.test/'));
  }, skip: MaqwatiApiConfig.origin == null);

  testWidgets('login opens the real OTP->Identity flow without pilot setup',
      (tester) async {
    await tester.pumpWidget(const QatLinkApp());
    await tester.enterText(find.byKey(const Key('login_phone')), '771234567');
    await tester.ensureVisible(find.byKey(const Key('login_with_otp')));
    await tester.tap(find.byKey(const Key('login_with_otp')));
    await tester.pumpAndSettle();
    final otp = tester.widget<Fin25OtpScreen>(find.byType(Fin25OtpScreen));
    expect(otp.baseUri, MaqwatiApiConfig.origin);
    expect(otp.identityBaseUri, MaqwatiApiConfig.origin);
    expect(otp.manualRequestIdOnly, isFalse);
    expect(find.byKey(const Key('otp_request')), findsOneWidget);
    expect(find.byKey(const Key('approved_blue_3d_maqwati_wordmark')),
        findsOneWidget);
    expect(find.byKey(const Key('maqwati_horizontal_logo')), findsNothing);
    expect(find.text('التحقق من رقم الجوال'), findsOneWidget);
    expect(find.byKey(const Key('otp_request_id')), findsNothing);
    expect(find.byKey(const Key('pilot_url')), findsNothing);
    expect(find.byKey(const Key('pilot_access_key')), findsNothing);
    expect(find.byKey(const Key('otp_manual_request_id')), findsNothing);
    // Neither a financial dashboard nor an SMS request is created by navigation.
    expect(find.text('الحركة'), findsNothing);
  }, skip: MaqwatiApiConfig.origin == null);

  testWidgets(
      'forgot PIN uses the existing OTP route in the selected preview palette',
      (tester) async {
    await tester.pumpWidget(const QatLinkApp());
    await tester.tap(find.byTooltip('اختيار المظهر الوردي'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('login_phone')), '771234567');
    final recover = find.byKey(const Key('login_forgot_pin'));
    await tester.ensureVisible(recover);
    await tester.tap(recover);
    await tester.pumpAndSettle();
    final otp = tester.widget<Fin25OtpScreen>(find.byType(Fin25OtpScreen));
    expect(otp.baseUri, MaqwatiApiConfig.origin);
    expect(otp.registrationPink, isNull);
    expect(otp.appearancePreviewPink, isTrue);
    expect(
        Theme.of(tester.element(find.byKey(const Key('otp_request'))))
            .extension<PremiumVisualPalette>()!
            .feminineIdentity,
        isTrue);
    expect(find.byKey(const Key('otp_request')), findsOneWidget);
    expect(find.byKey(const Key('otp_code')), findsNothing);
  }, skip: MaqwatiApiConfig.origin == null);

  testWidgets('registration uses same origin and explicitly requested role',
      (tester) async {
    await tester.pumpWidget(const QatLinkApp());
    await tester.ensureVisible(find.byKey(const Key('open_registration')));
    await tester.tap(find.byKey(const Key('open_registration')));
    await tester.pumpAndSettle();
    final gender = find.byKey(const Key('register_profile_gender'));
    await tester.ensureVisible(gender);
    await tester.tap(gender);
    await tester.pumpAndSettle();
    await tester.tap(find.text('أنثى').last);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('register_name')), 'متجر تجريبي');
    await tester.enterText(
        find.byKey(const Key('register_phone')), '771234567');
    await tester.enterText(find.byKey(const Key('register_pin')), '1234');
    await tester.enterText(
        find.byKey(const Key('register_confirm_pin')), '1234');
    await tester.ensureVisible(find.byKey(const Key('register_submit')));
    await tester.tap(find.byKey(const Key('register_submit')));
    await tester.pumpAndSettle();
    final otp = tester.widget<Fin25OtpScreen>(find.byType(Fin25OtpScreen));
    expect(otp.baseUri, MaqwatiApiConfig.origin);
    expect(otp.identityBaseUri, MaqwatiApiConfig.origin);
    expect(otp.requestedRole, 'merchant');
    expect(otp.registrationPink, isTrue);
    expect(
        Theme.of(tester.element(find.byKey(const Key('otp_request'))))
            .extension<PremiumVisualPalette>()!
            .feminineIdentity,
        isTrue);
    expect(otp.displayName, 'متجر تجريبي');
  }, skip: MaqwatiApiConfig.origin == null);
}
