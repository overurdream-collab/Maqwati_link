import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_io.dart';
import 'package:qat_link/services/offline/financial_vault.dart';

void main() {
  test(
      'encrypted outbox survives reopen, replays a lost acknowledgement with the same key, preserves exact amounts and remaps local contacts atomically',
      () async {
    final directory = await Directory.systemTemp.createTemp('maqwati-vault-');
    addTearDown(() => directory.delete(recursive: true));
    final secret = await AesGcm.with256bits().newSecretKey(),
        file = '${directory.path}/account.db';
    Future<FinancialVault> open() => FinancialVault.open(
        owner: 'verified-merchant',
        role: 'merchant',
        origin: 'https://test.example',
        factory: databaseFactoryIo,
        databasePath: file,
        testKey: secret);
    var vault = await open();
    final contact = await vault.stage('v1/merchant/contacts',
        {'name': 'اسم مالي خاص', 'phone': '+967739333005'},
        idempotencyKey: 'contact-key');
    final op = await vault.stage(
        'v1/merchant/claims',
        {
          'contact_id': contact['id'],
          'amount': '9007199254740991.0001',
          'currency': 'YER',
          'type': 'debt'
        },
        idempotencyKey: 'operation-key');
    expect((await vault.pending()).map((r) => r['key']).toList(),
        ['contact-key', 'operation-key']);
    await vault.close();
    final encrypted = await File(file).readAsString();
    expect(encrypted, isNot(contains('اسم مالي خاص')));
    expect(encrypted, isNot(contains('9007199254740991.0001')));
    expect(encrypted, isNot(contains('+967739333005')));
    vault = await open();
    var attempts = 0;
    final committed = <String, Map<String, dynamic>>{};
    Future<Map<String, dynamic>> send(
        String route, Map<String, dynamic> body, String key) async {
      if (route.endsWith('/contacts'))
        return {'id': '11111111-1111-4111-8111-111111111111'};
      expect(body['contact_id'], '11111111-1111-4111-8111-111111111111');
      expect(body['amount'], '9007199254740991.0001');
      expect(body['client_operation_id'], op['id']);
      committed.putIfAbsent(
          key, () => {'id': body['client_operation_id'], 'status': 'pending'});
      if (attempts++ == 0)
        throw const SocketException('response lost after server commit');
      return committed[key]!;
    }

    await expectLater(vault.flush(send), throwsA(isA<SocketException>()));
    expect((await vault.pending()).single['key'], 'operation-key');
    await vault.close();
    vault = await open();
    await vault.flush(send);
    expect(attempts, 2);
    expect(committed.length, 1);
    expect(await vault.pending(), isEmpty);
    expect((await vault.entry('operation-key'))!['state'], 'acknowledged');
    await vault.close();
  });
  test(
      'concurrent retries share one durable record, changed payloads cannot overwrite it, and incorrect encryption identity fails closed',
      () async {
    final directory = await Directory.systemTemp.createTemp('maqwati-vault-');
    addTearDown(() => directory.delete(recursive: true));
    final key = await AesGcm.with256bits().newSecretKey(),
        file = '${directory.path}/account.db';
    final vault = await FinancialVault.open(
        owner: 'verified-owner',
        role: 'merchant',
        origin: 'https://test.example',
        factory: databaseFactoryIo,
        databasePath: file,
        testKey: key);
    final body = {'amount': '1.0001', 'currency': 'SAR', 'type': 'payment'};
    final results = await Future.wait(List.generate(
        12,
        (_) => vault.stage(
            'v1/relationships/11111111-1111-4111-8111-111111111111/operations',
            body,
            idempotencyKey: 'same-key')));
    expect(results.map((r) => r['id']).toSet(), hasLength(1));
    expect(await vault.pending(), hasLength(1));
    await expectLater(
        vault.stage(
            'v1/relationships/11111111-1111-4111-8111-111111111111/operations',
            {...body, 'amount': '2.0001'},
            idempotencyKey: 'same-key'),
        throwsA(isA<FinancialVaultException>()));
    await vault.close();
    await expectLater(
        FinancialVault.open(
            owner: 'another-owner',
            role: 'merchant',
            origin: 'https://test.example',
            factory: databaseFactoryIo,
            databasePath: file,
            testKey: key),
        throwsA(anything));
  });
  test(
      'optional transfer image remains encrypted and available through retry until a durable acknowledgement',
      () async {
    final directory = await Directory.systemTemp.createTemp('maqwati-vault-');
    addTearDown(() => directory.delete(recursive: true));
    final key = await AesGcm.with256bits().newSecretKey(),
        file = '${directory.path}/account.db';
    final vault = await FinancialVault.open(
        owner: 'customer',
        role: 'customer',
        origin: 'https://test.example',
        factory: databaseFactoryIo,
        databasePath: file,
        testKey: key);
    final image = base64Encode(utf8.encode('private original payment image'));
    final row = await vault.stage(
        'v1/relationships/11111111-1111-4111-8111-111111111111/operations',
        {
          'amount': '1.0001',
          'currency': 'USD',
          'type': 'payment',
          'payment_reference': 'REFERENCE-PRIVATE',
          'payment_receipt_base64': image,
          'payment_receipt_mime': 'image/png'
        },
        idempotencyKey: 'photo-key');
    expect((row['body'] as Map).containsKey('payment_receipt_base64'), false);
    final stored = await File('$file.image.${row['blob']}').readAsString();
    expect(stored, isNot(contains(image)));
    expect(stored, isNot(contains('REFERENCE-PRIVATE')));
    await vault.flush((route, body, key) async {
      expect(body['payment_receipt_base64'], image);
      return {'id': row['id'], 'status': 'pending'};
    });
    expect(await File('$file.image.${row['blob']}').exists(), false);
    await vault.close();
  });
  test(
      'cache eviction never removes unsent money and credit warnings survive acknowledgement pruning and reopen',
      () async {
    final directory = await Directory.systemTemp.createTemp('maqwati-vault-');
    addTearDown(() => directory.delete(recursive: true));
    final key = await AesGcm.with256bits().newSecretKey();
    final file = '${directory.path}/account.db';
    Future<FinancialVault> open() => FinancialVault.open(
        owner: 'merchant',
        role: 'merchant',
        origin: 'https://test.example',
        factory: databaseFactoryIo,
        databasePath: file,
        testKey: key);
    var vault = await open();
    final row = await vault.stage(
        'v1/merchant/claims',
        {
          'contact_id': '11111111-1111-4111-8111-111111111111',
          'amount': '10.0001',
          'currency': 'YER',
          'type': 'debt'
        },
        idempotencyKey: 'durable-money');
    for (var i = 0; i < 85; i++) {
      await vault.saveRead('page-$i', {
        'items': [i]
      });
    }
    expect(await vault.cachedRead('page-0'), isNull);
    expect(await vault.cachedRead('page-84'), isNotNull);
    expect((await vault.pending()).single['key'], 'durable-money');
    await vault.flush((route, body, key) async => {
          'id': row['id'],
          'status': 'pending',
          'credit_warning': {
            'currency': 'YER',
            'limit_amount': '5.0000',
            'projected_balance': '10.0001'
          }
        });
    await vault.reconcile({}, {row['id'] as String});
    expect(await vault.entry('durable-money'), isNull);
    await vault.close();
    vault = await open();
    final warnings = await vault.creditWarnings();
    expect(warnings.single['projected_balance'], '10.0001');
    await vault.dismissCreditWarning(row['id'] as String);
    expect(await vault.creditWarnings(), isEmpty);
    await vault.close();
  });
}
