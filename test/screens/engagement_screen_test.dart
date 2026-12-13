import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/screens/engagement_screens.dart';
import 'package:qat_link/services/fin08_api_client.dart';

const surveyId = '11111111-1111-4111-8111-111111111111';
const questionId = '22222222-2222-4222-8222-222222222222';
http.Response response(Object value) => http.Response(jsonEncode(value), 200,
    headers: {'content-type': 'application/json; charset=utf-8'});
void main() {
  testWidgets(
      'anonymous survey persists capability before grant and retries the same token after ambiguous submission',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    const storage = FlutterSecureStorage();
    final writes = <Map<String, dynamic>>[];
    var submissions = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET')
        return response({
          'id': surveyId,
          'title': 'استبيان خاص',
          'description': 'تجربة خصوصية',
          'anonymous': true,
          'allow_edit': true,
          'eligible': true,
          'issued': false,
          'privacy_scope': 'opaque-account-bound-scope',
          'questions': [
            {
              'id': questionId,
              'position': 1,
              'type': 'yes_no',
              'label': 'هل الخدمة جيدة؟',
              'required': true
            }
          ]
        });
      final body = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
      writes.add({'path': request.url.path, ...body});
      if (request.url.path.endsWith('/grant')) {
        final stored = jsonDecode((await storage.read(
            key: 'survey-private-opaque-account-bound-scope'))!);
        expect(stored['token'], body['token']);
        expect((body['token'] as String).length, 43);
        return response({'signature': 'a' * 64});
      }
      if (request.url.path.endsWith('/respond')) {
        final stored = jsonDecode((await storage.read(
            key: 'survey-private-opaque-account-bound-scope'))!);
        expect(stored['signature'], body['signature']);
        if (submissions++ == 0) return http.Response('{}', 503);
        return response({'version': 1});
      }
      throw StateError('Unexpected request');
    });
    addTearDown(client.close);
    final gateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://api.example.test/'),
        client: client,
        accessToken: () async => 'verified-session');
    await tester.pumpWidget(MaterialApp(
        home: SurveyParticipationScreen(
            gateway: gateway, surveyId: surveyId, storage: storage)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرسال الإجابات'));
    await tester.pumpAndSettle();
    expect(writes, isEmpty);
    expect(find.text('اختر إجابة'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<Object>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('نعم').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرسال الإجابات'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرسال الإجابات'));
    await tester.pumpAndSettle();
    expect(writes.where((r) => (r['path'] as String).endsWith('/grant')),
        hasLength(1));
    final replies = writes
        .where((r) => (r['path'] as String).endsWith('/respond'))
        .toList();
    expect(replies, hasLength(2));
    expect(replies[0]['token'], replies[1]['token']);
    expect(replies[1]['answers'], {questionId: true});
    expect(find.text('تم إرسال إجابتك بنجاح.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('server draft version is preserved across repeated saves',
      (tester) async {
    final versions = <int>[];
    final client = MockClient((request) async {
      if (request.method == 'GET')
        return response({
          'id': surveyId,
          'title': 'مسودة خاصة',
          'description': 'حفظ آمن',
          'anonymous': false,
          'allow_edit': true,
          'eligible': true,
          'draft': {'version': 4, 'answers': {}},
          'privacy_scope': 'named-scope',
          'questions': [
            {
              'id': questionId,
              'position': 1,
              'type': 'yes_no',
              'label': 'سؤال اختياري',
              'required': false
            }
          ]
        });
      final body = jsonDecode(request.body);
      versions.add(body['version'] as int);
      return response({'version': versions.last + 1});
    });
    addTearDown(client.close);
    final gateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://api.example.test/'),
        client: client,
        accessToken: () async => 'verified');
    await tester.pumpWidget(MaterialApp(
        home: SurveyParticipationScreen(gateway: gateway, surveyId: surveyId)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ مسودة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ مسودة'));
    await tester.pumpAndSettle();
    expect(versions, [4, 5]);
    expect(find.text('حُفظت المسودة.'), findsOneWidget);
  });
  test(
      'engagement route whitelist rejects admin paths and invalid methods without network',
      () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return response({});
    });
    addTearDown(client.close);
    final gateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://api.example.test/'),
        client: client,
        accessToken: () async => 'verified');
    expect(() => gateway.sendEngagement('POST', '../admin/api'),
        throwsArgumentError);
    expect(
        () => gateway.sendEngagement('POST', 'surveys'), throwsArgumentError);
    expect(() => gateway.sendEngagement('GET', 'settings', offset: 20),
        throwsArgumentError);
    expect(calls, 0);
  });
}
