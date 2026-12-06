import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/screens/subscriptions_screen.dart';
import 'package:qat_link/services/fin08_api_client.dart';

void main() {
  testWidgets(
      'verified user creates a quote from server plan/account IDs without submitting price or account role',
      (tester) async {
    final writes = <http.Request>[];
    final requests = <Map<String, dynamic>>[];
    const plan = {
      'id': '11111111-1111-4111-8111-111111111111',
      'name': 'فضية العميل',
      'price': '9.0001',
      'currency': 'SAR',
      'duration_days': 31,
      'limits': {'financial_merchants': 3, 'browsed_stores': 20}
    };
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        writes.add(request);
        final row = {
          'id': '33333333-3333-4333-8333-333333333333',
          'plan_snapshot': plan,
          'status': 'new',
          'version': 1,
          'payment_account_snapshot': {'instructions': 'حساب اختبار'}
        };
        requests.add(row);
        return http.Response(jsonEncode(row), 201,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }
      return http.Response(
          jsonEncode(request.url.path.endsWith('/catalog')
              ? {
                  'items': [plan],
                  'payment_accounts': [
                    {
                      'id': '22222222-2222-4222-8222-222222222222',
                      'label': 'حساب اختبار',
                      'provider': 'test',
                      'recipient': 'synthetic',
                      'instructions': 'لا تحوّل أموالًا لهذا الحساب'
                    }
                  ],
                  'limit_labels': {
                    'financial_merchants': 'التجار المرتبطون ماليًا',
                    'browsed_stores': 'تصفح المتاجر'
                  }
                }
              : {'requests': requests, 'periods': [], 'notifications': []}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    addTearDown(client.close);
    final gateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://api.example.test/'),
        client: client,
        accessToken: () async => 'verified-test-session');
    await tester.pumpWidget(MaterialApp(
        home: Directionality(
            textDirection: TextDirection.rtl,
            child: SubscriptionsScreen(gateway: gateway))));
    await tester.pumpAndSettle();
    expect(find.text('فضية العميل'), findsOneWidget);
    expect(find.text('التجار المرتبطون ماليًا: 3'), findsOneWidget);
    await tester.tap(find.text('اشتراك الآن'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إنشاء طلب الاشتراك'));
    await tester.pumpAndSettle();
    expect(writes, hasLength(1));
    expect(jsonDecode(writes.single.body), {
      'plan_id': plan['id'],
      'payment_account_id': '22222222-2222-4222-8222-222222222222',
      'kind': 'new'
    });
    expect(
        writes.single.headers['authorization'], 'Bearer verified-test-session');
    expect(writes.single.headers['Idempotency-Key'], isNotEmpty);
    expect(find.text('إرفاق الإيصال / تقديم التوضيح'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  test('subscription transport rejects arbitrary/admin paths before networking',
      () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);
    final gateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://api.example.test'),
        client: client,
        accessToken: () async => 'session');
    expect(() => gateway.sendSubscription('POST', '../admin/api/billing'),
        throwsArgumentError);
    expect(
        () => gateway.sendSubscription(
            'POST', 'requests/11111111-1111-4111-8111-111111111111/approve'),
        throwsArgumentError);
    expect(calls, 0);
  });
}
