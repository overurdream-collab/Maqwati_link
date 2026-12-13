import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/widgets/app_chrome.dart';
import 'package:qat_link/widgets/workspace_scaffold.dart';
import 'package:qat_link/widgets/notifications/subscription_notifications_host.dart';

void main() {
  for (final kind in ['subscription', 'engagement', 'staff']) {
    testWidgets('$kind notice opens inside the authenticated navigation shell',
        (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      final client = MockClient((request) async {
        final path = request.url.path;
        Map<String, dynamic> data = {
          'items': [],
          'requests': [],
          'periods': []
        };
        if (request.method == 'GET') {
          if (path.endsWith('/notifications') &&
              path.contains(kind == 'subscription'
                  ? '/subscriptions/'
                  : '/engagement/') &&
              kind != 'staff') {
            data = {
              'items': [
                {
                  'id': '11111111-1111-4111-8111-111111111111',
                  'message': 'تنبيه اختباري'
                }
              ]
            };
          }
          if (kind == 'staff' && path.endsWith('/staff/mine')) {
            data = {
              'items': [
                {
                  'id': '22222222-2222-4222-8222-222222222222',
                  'status': 'invited',
                  'merchant_name': 'متجر اصطناعي'
                }
              ]
            };
          }
        }
        return http.Response(jsonEncode(data), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      });
      addTearDown(client.close);
      final gateway = Fin08HttpClaimsGateway(
          baseUri: Uri.parse('https://api.example.test/'),
          client: client,
          accessToken: () async => 'synthetic-session');
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: SubscriptionNotificationsHost(
          gateway: gateway,
          navigatorKey: navigator,
          child: WorkspaceScaffold(
            navigatorKey: navigator,
            page: const Center(child: Text('account root')),
            bottomBar: AppBottomBar.customer(
                selectedIndex: 0,
                onSelect: (_) {
                  navigator.currentState!.popUntil((route) => route.isFirst);
                }),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final label = switch (kind) {
        'subscription' => 'عرض الاشتراك',
        'engagement' => 'شاركنا رأيك',
        _ => 'عرض الدعوات',
      };
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(navigator.currentState!.canPop(), isTrue);
      expect(find.byKey(const Key('customer_nav_0')).hitTestable(),
          findsOneWidget);
      expect(
          find.text(switch (kind) {
            'subscription' => 'باقتي واشتراكاتي',
            'engagement' => 'شاركنا رأيك',
            _ => 'حسابات العمل',
          }),
          findsOneWidget);
      await tester.tap(find.byKey(const Key('customer_nav_0')));
      await tester.pumpAndSettle();
      expect(navigator.currentState!.canPop(), isFalse);
      expect(find.text('account root'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
