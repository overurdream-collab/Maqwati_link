import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qat_link/services/identity_session_client.dart';
import 'package:qat_link/services/identity_session_coordinator.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/session_store.dart';

class RotatingClient extends IdentitySessionClient {
  RotatingClient()
      : super(
            baseUri: Uri.parse('https://api.example.test'),
            httpClient: MockClient((_) async => http.Response('{}', 500)));
  final completion = Completer<IdentitySession>();
  int calls = 0;
  int revocations = 0;
  @override
  Future<IdentitySession> refresh(
      {required String refreshToken, required String deviceId}) {
    calls++;
    return completion.future;
  }

  @override
  Future<void> logout(
      {required String accessToken, String? refreshToken}) async {
    revocations++;
  }
}

void main() {
  const old = IdentitySession(
      accessToken: 'old', id: 'm1', role: 'merchant', refreshToken: 'r');
  const next = IdentitySession(
      accessToken: 'new', id: 'm1', role: 'merchant', refreshToken: 'rotated');

  test('concurrent 401s share a rotation and persist the latest credentials',
      () async {
    final client = RotatingClient();
    final store = MemorySessionStore(old);
    final sessions = IdentitySessionCoordinator(
        session: old,
        client: client,
        store: store,
        deviceId: () async => 'device');
    final a = sessions.refreshAfterUnauthorized('old');
    final b = sessions.refreshAfterUnauthorized('old');
    await Future<void>.delayed(Duration.zero);
    expect(client.calls, 1);
    client.completion.complete(next);
    expect(await Future.wait([a, b]), ['new', 'new']);
    expect((await store.read())?.refreshToken, 'rotated');
    expect(await sessions.refreshAfterUnauthorized('old'), 'new');
    expect(client.calls, 1);
  });

  test(
      'logout during rotation revokes the new session without resurrecting storage',
      () async {
    final client = RotatingClient();
    final store = MemorySessionStore(old);
    final sessions = IdentitySessionCoordinator(
        session: old,
        client: client,
        store: store,
        deviceId: () async => 'device');
    final refresh = sessions.refreshAfterUnauthorized('old');
    final rejected =
        expectLater(refresh, throwsA(isA<IdentitySessionException>()));
    await Future<void>.delayed(Duration.zero);
    final stopped = sessions.stop();
    client.completion.complete(next);
    await stopped;
    await rejected;
    await store.clear();
    expect(client.revocations, 1);
    expect(await store.read(), isNull);
  });

  test(
      'financial retry preserves body and idempotency and stops after second 401',
      () async {
    final requests = <http.Request>[];
    var refreshes = 0;
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response('{"error":"unauthorized"}', 401);
    });
    addTearDown(client.close);
    final gateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://api.example.test/'),
        client: client,
        accessToken: () async => 'old',
        onUnauthorized: (_) async {
          refreshes++;
          return 'new';
        });
    await expectLater(
        gateway.sendFinancial('POST', 'v1/relationships/r/operations',
            body: {'amount': '1.0001', 'currency': 'YER'},
            idempotencyKey: 'same-operation-key'),
        throwsA(
            isA<Fin08ApiError>().having((e) => e.statusCode, 'status', 401)));
    expect(requests.length, 2);
    expect(refreshes, 1);
    expect(requests[0].body, requests[1].body);
    expect(requests[0].headers['Idempotency-Key'],
        requests[1].headers['Idempotency-Key']);
    expect(requests[1].headers['authorization'], 'Bearer new');
  });
}
