import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/screens/fin25_pilot_setup_screen.dart';
import 'package:qat_link/screens/fin25_otp_screen.dart';
import 'package:qat_link/screens/role_home_screen.dart';
import 'package:qat_link/services/identity_session_client.dart';
import 'package:qat_link/theme/account_appearance.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/theme/premium_tokens.dart';

void main() {
  test('pilot accepts an HTTPS origin and rejects credentials or path', () {
    expect(fin25PilotOrigin(' https://test.example '), Uri.parse('https://test.example/'));
    for (final bad in ['http://test.example', 'https://localhost',
      'https://127.0.0.1', 'https://user:pass@test.example',
      'https://test.example/v1', 'https://test.example?key=secret',
      'https://test.example#secret', '']) {
      expect(fin25PilotOrigin(bad), isNull, reason: bad);
    }
  });

  testWidgets('setup validates and opens OTP without sending automatically', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Fin25PilotSetupScreen()));
    await tester.ensureVisible(find.byKey(const Key('pilot_continue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pilot_continue')));
    await tester.pumpAndSettle();
    expect(find.byType(Fin25OtpScreen), findsNothing);
    await tester.enterText(find.byKey(const Key('pilot_url')), 'https://test.example');
    await tester.enterText(find.byKey(const Key('pilot_phone')), '700000009');
    await tester.ensureVisible(find.byKey(const Key('pilot_continue')));
    await tester.tap(find.byKey(const Key('pilot_continue')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('otp_request')), findsOneWidget);
    expect(find.byKey(const Key('otp_code')), findsNothing);
  });


  testWidgets('manual login pilot does not allow phone-originated OTP requests',
      (tester) async {
    var smsRequests = 0;
    var verifications = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/request')) {
        smsRequests++;
        return http.Response('{"error":"blocked"}', 403);
      }
      verifications++;
      return http.Response('{"verified":true,"proofToken":"11111111-1111-4111-8111-11111111111122222222-2222-4222-8222-222222222222"}', 200);
    });
    addTearDown(client.close);
    await tester.pumpWidget(MaterialApp(home: Fin25OtpScreen(
      phone: '+967700000009', baseUri: Uri.parse('https://test.example/'),
      manualRequestIdOnly: true, httpClient: client)));
    expect(find.byKey(const Key('otp_request')), findsNothing);
    expect(find.byKey(const Key('otp_manual_request_id')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('otp_manual_request_id')),
        '11111111-1111-4111-8111-111111111111');
    await tester.tap(find.byKey(const Key('otp_manual_continue')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('otp_code')), findsOneWidget);
    expect(smsRequests, 0);
    await tester.enterText(find.byKey(const Key('otp_code')), '123456');
    await tester.ensureVisible(find.byKey(const Key('otp_verify')));
    await tester.tap(find.byKey(const Key('otp_verify')));
    await tester.pumpAndSettle();
    expect(verifications, 1);
    expect(smsRequests, 0);
  });

  testWidgets('one tap sequence creates one request and verifies without login', (tester) async {
    final pending = Completer<http.Response>();
    var requests = 0;
    var verifications = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/request')) {
        requests++;
        return pending.future;
      }
      verifications++;
      return http.Response('{"verified":true,"proofToken":"11111111-1111-4111-8111-11111111111122222222-2222-4222-8222-222222222222"}', 200);
    });
    addTearDown(client.close);
    await tester.pumpWidget(MaterialApp(home: Fin25OtpScreen(
      phone: '+967700000009', baseUri: Uri.parse('https://test.example/'),
      httpClient: client)));
    expect(requests, 0);
    await tester.tap(find.byKey(const Key('otp_request')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('otp_request')));
    await tester.pump();
    expect(requests, 1);
    pending.complete(http.Response(
      '{"requestId":"11111111-1111-4111-8111-111111111111","expiresInSeconds":300}', 202));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('otp_request_id')), findsOneWidget);
    expect(find.byKey(const Key('otp_request')), findsNothing);
    await tester.enterText(find.byKey(const Key('otp_code')), '123456');
    await tester.ensureVisible(find.byKey(const Key('otp_verify')));
    await tester.tap(find.byKey(const Key('otp_verify')));
    await tester.pumpAndSettle();
    expect(verifications, 1);
    expect(find.textContaining('تم التحقق من ملكية الرقم.'), findsOneWidget);
    expect(find.textContaining('never-show-this'), findsNothing);
    expect(find.byKey(const Key('otp_verify')), findsNothing);
    expect(find.byType(Fin25OtpScreen), findsOneWidget);
  });

  _premiumRouteTests();
}

class _FakeIdentityClient extends IdentitySessionClient {
  _FakeIdentityClient()
      : super(
          baseUri: Uri.parse('https://test.example/'),
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        );

  @override
  Future<IdentitySession> exchange({
    required String proofToken,
    required String deviceId,
    String? requestedRole,
    String? displayName,
  }) async =>
      const IdentitySession(
        accessToken:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        id: 'account-one',
        role: 'merchant',
        displayName: 'متجر تجريبي',
      );
}

void _premiumRouteTests() {
  testWidgets('verified registration activates the pink workspace palette',
      (tester) async {
    final appearance = AccountAppearance(MemoryAppearanceStore());
    addTearDown(appearance.dispose);
    final httpClient = MockClient((_) async => http.Response(
          '{"verified":true,"proofToken":"11111111-1111-4111-8111-11111111111122222222-2222-4222-8222-222222222222"}',
          200,
        ));
    addTearDown(httpClient.close);
    await tester.pumpWidget(AppearanceScope(
      appearance: appearance,
      child: ListenableBuilder(
        listenable: appearance,
        builder: (_, __) => MaterialApp(
          theme: AppTheme.build(dark: false, pink: appearance.pink),
          home: Fin25OtpScreen(
            phone: '+967700000009',
            baseUri: Uri.parse('https://test.example/'),
            httpClient: httpClient,
            identityClient: _FakeIdentityClient(),
            manualRequestIdOnly: true,
            requestedRole: 'merchant',
            registrationPink: true,
          ),
        ),
      ),
    ));
    expect(appearance.hasAccount, isFalse);
    await tester.enterText(find.byKey(const Key('otp_manual_request_id')),
        '11111111-1111-4111-8111-111111111111');
    await tester.tap(find.byKey(const Key('otp_manual_continue')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('otp_code')), '123456');
    final verify = find.byKey(const Key('otp_verify'));
    await tester.ensureVisible(verify);
    await tester.tap(verify);
    await tester.pumpAndSettle();
    expect(appearance.hasAccount, isTrue);
    expect(appearance.pink, isTrue);
    expect(Theme.of(tester.element(find.byType(RoleHomeScreen)))
        .extension<PremiumVisualPalette>()!.feminineIdentity, isTrue);
  });

  testWidgets('successful OTP login opens the premium shell, not legacy home',
      (tester) async {
    final httpClient = MockClient((_) async => http.Response(
          '{"verified":true,"proofToken":"11111111-1111-4111-8111-11111111111122222222-2222-4222-8222-222222222222"}',
          200,
        ));
    addTearDown(httpClient.close);
    await tester.pumpWidget(MaterialApp(
      home: Fin25OtpScreen(
        phone: '+967700000009',
        baseUri: Uri.parse('https://test.example/'),
        httpClient: httpClient,
        identityClient: _FakeIdentityClient(),
        manualRequestIdOnly: true,
        isDark: true,
      ),
    ));
    await tester.enterText(
      find.byKey(const Key('otp_manual_request_id')),
      '11111111-1111-4111-8111-111111111111',
    );
    await tester.tap(find.byKey(const Key('otp_manual_continue')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('otp_code')), '123456');
    await tester.ensureVisible(find.byKey(const Key('otp_verify')));
    await tester.tap(find.byKey(const Key('otp_verify')));
    await tester.pumpAndSettle();

    final roleHome = tester.widget<RoleHomeScreen>(
      find.byType(RoleHomeScreen),
    );
    expect(roleHome.usePremiumUi, isTrue);
    expect(roleHome.isDark, isTrue);
  });
}
