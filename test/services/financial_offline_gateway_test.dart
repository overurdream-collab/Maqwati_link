import 'dart:async';
import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:qat_link/models/app_models.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/services/financial_sync.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/offline/financial_vault.dart';

void main() {
  test('an incomplete phone cannot create an offline contact dependency',
      () async {
    final vault = await FinancialVault.open(
        owner: 'verified-merchant',
        role: 'merchant',
        origin: 'https://test.example',
        factory: newDatabaseFactoryMemory(),
        databasePath: 'offline-contacts',
        testKey: await AesGcm.with256bits().newSecretKey());
    final client = MockClient((_) async => throw http.ClientException('offline'));
    final gateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://test.example'),
        client: client,
        accessToken: () async => 'verified-session',
        vault: Future.value(vault));
    addTearDown(() async {
      await gateway.stopOutbox();
      client.close();
      await vault.close();
    });
    await expectLater(
        gateway.createMerchantContact(name: 'عميل اصطناعي', phone: '39881005'),
        throwsA(isA<Fin08ApiError>()
            .having((error) => error.code, 'code', 'invalid_contact_phone')));
    expect(await vault.pending(), isEmpty);
    for (final (raw, expected) in [
      ('739881005', '+967739881005'),
      ('00967 739-881-006', '+967739881006'),
      ('+966 555-010-010', '+966555010010')
    ]) {
      final result = await gateway.createMerchantContact(
          name: 'عميل اصطناعي', phone: raw);
      expect(result.phone, expected);
    }
    expect(await vault.pending(), hasLength(3));
  });
  test(
      'verified merchant records an offline contact and exact debt, sees them pending, then automatically uploads each once after a lost response',
      () async {
    var online = false, lost = false;
    final committed = <String, Map<String, dynamic>>{},
        attempts = <String, List<String>>{};
    final vault = await FinancialVault.open(
        owner: 'verified-merchant',
        role: 'merchant',
        origin: 'https://test.example',
        factory: newDatabaseFactoryMemory(),
        databasePath: 'offline',
        testKey: await AesGcm.with256bits().newSecretKey());
    final client = MockClient((request) async {
      if (!online) throw http.ClientException('offline');
      if (request.method == 'GET')
        throw http.ClientException(
            'no server projection in this transport test');
      final key = request.headers['Idempotency-Key'] ??
          request.headers['idempotency-key']!;
      attempts.putIfAbsent(key, () => []).add(request.body);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final response = committed.putIfAbsent(
          key,
          () => {
                'id': body['client_contact_id'] ?? body['client_operation_id'],
                'created_at': DateTime.now().toUtc().toIso8601String(),
                if (body['name'] != null) ...{
                  'name': body['name'],
                  'phone': body['phone']
                }
              });
      if (body['amount'] != null && !lost) {
        lost = true;
        throw http.ClientException('response lost after commit');
      }
      return http.Response(jsonEncode(response), 201,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final gateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://test.example'),
        client: client,
        accessToken: () async => 'verified-session',
        vault: Future.value(vault));
    final state = AppState(),
        sync = FinancialSyncController(
            gateway: gateway,
            state: state,
            subject: 'verified-merchant',
            merchant: true);
    await sync.start();
    final contact = await gateway.createMerchantContact(
        name: 'عميل دون شبكة', phone: '+967739333006');
    await gateway.createMerchantClaim(
        contactId: contact.id,
        amount: Decimal.parse('9007199254740991.0001'),
        currency: CurrencyCode.yer,
        idempotencyKey: 'stable-offline-key');
    for (var i = 0; i < 50 && state.movements.value.isEmpty; i++)
      await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(state.customers.value.single.name, 'عميل دون شبكة');
    expect(state.movements.value.single.amount.toString(),
        '9007199254740991.0001');
    expect(state.movements.value.single.status, MovementStatus.pending);
    expect(state.serverTotals(CurrencyCode.yer), isNull);
    expect((await vault.pending()).length, 2);
    online = true;
    final until = DateTime.now().add(const Duration(seconds: 6));
    while ((await vault.pending()).isNotEmpty && DateTime.now().isBefore(until))
      await Future<void>.delayed(const Duration(
          milliseconds: 50)); // actual automatic timer retries a lost ACK
    expect(committed.length, 2, reason: '${gateway.lastOutboxError}');
    expect((await vault.pending()), isEmpty);
    expect(attempts['stable-offline-key']!.length, 2);
    expect(attempts['stable-offline-key']!.toSet().length, 1);
    final sent = jsonDecode(attempts['stable-offline-key']!.first) as Map;
    expect(sent['amount'], '9007199254740991.0001');
    expect(sent['occurred_at'], isNotEmpty);
    expect(sent['client_operation_id'], isNotEmpty);
    sync.dispose();
    await gateway.stopOutbox();
    client.close();
    await vault.close();
    state.dispose();
  });
  test(
      'server business rejection remains encrypted for explicit review and cannot change approved balance',
      () async {
    final vault = await FinancialVault.open(
        owner: 'verified-merchant',
        role: 'merchant',
        origin: 'https://test.example',
        factory: newDatabaseFactoryMemory(),
        databasePath: 'reject',
        testKey: await AesGcm.with256bits().newSecretKey());
    final client = MockClient(
        (_) async => http.Response('{"error":"subscription_limit"}', 403));
    final gateway = Fin08HttpClaimsGateway(
        baseUri: Uri.parse('https://test.example'),
        client: client,
        accessToken: () async => 'verified',
        vault: Future.value(vault));
    await gateway.createMerchantClaim(
        contactId: '00000000-0000-4000-8000-000000000001',
        amount: Decimal.parse('25.0001'),
        currency: CurrencyCode.usd,
        idempotencyKey: 'review-key');
    await gateway.flushOutbox();
    expect((await vault.pending()).single['state'], 'needs_review');
    await gateway.stopOutbox();
    client.close();
    await vault.close();
  });
}
