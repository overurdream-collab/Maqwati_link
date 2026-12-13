import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/screens/staff_screens.dart';
import 'package:qat_link/services/fin08_api_client.dart';

void main() {
  testWidgets(
      'staff workspace refresh removes revoked membership controls without replacing personal session',
      (tester) async {
    var active = true;
    final requests = <http.Request>[];
    final member = {
      'id': '11111111-1111-4111-8111-111111111111',
      'merchant_id': '22222222-2222-4222-8222-222222222222',
      'merchant_name': 'متجر الاختبار',
      'name': 'موظف مستقل',
      'status': 'active',
      'effective_permissions': ['bookings.read']
    };
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response(
          jsonEncode({
            'items': active ? [member] : []
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    addTearDown(client.close);
    final personal = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://api.example.test/'),
        client: client,
        accessToken: () async => 'employee-personal-session');
    await tester.pumpWidget(MaterialApp(
        home: StaffWorkspaceScreen(
            gateway: personal.forWorkspace(member['merchant_id'] as String),
            personalGateway: personal,
            member: member)));
    await tester.pumpAndSettle();
    expect(find.text('حجوزات المتجر'), findsOneWidget);
    expect(find.text('التقارير المالية'), findsNothing);
    expect(requests.single.headers['X-Merchant-Workspace'], isNull);
    active = false;
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(find.text('حجوزات المتجر'), findsNothing);
    expect(find.textContaining('سحبت صلاحية مساحة العمل'), findsOneWidget);
    expect(requests.last.headers['authorization'],
        'Bearer employee-personal-session');
    expect(tester.takeException(), isNull);
  });
}
