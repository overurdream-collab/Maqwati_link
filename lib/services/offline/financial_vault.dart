import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sembast/sembast.dart';
import 'vault_factory.dart';

class FinancialVaultException implements Exception {
  const FinancialVaultException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _VaultCodec extends AsyncContentCodecBase {
  _VaultCodec(this.key, this.identity);
  final SecretKey key;
  final String identity;
  final _algorithm = AesGcm.with256bits();
  @override
  Future<String> encodeAsync(Object? input) async {
    final box = await _algorithm.encrypt(utf8.encode(jsonEncode(input)),
        secretKey: key, aad: utf8.encode(identity));
    final packed = Uint8List(
        box.nonce.length + box.mac.bytes.length + box.cipherText.length);
    packed.setRange(0, 12, box.nonce);
    packed.setRange(12, 28, box.mac.bytes);
    packed.setRange(28, packed.length, box.cipherText);
    return base64Encode(packed);
  }

  @override
  Future<Object?> decodeAsync(String input) async {
    final bytes = base64Decode(input);
    if (bytes.length < 28)
      throw const FinancialVaultException('ملف الدفتر المحلي غير مكتمل.');
    final clear = await _algorithm.decrypt(
        SecretBox(bytes.sublist(28),
            nonce: bytes.sublist(0, 12), mac: Mac(bytes.sublist(12, 28))),
        secretKey: key,
        aad: utf8.encode(identity));
    return jsonDecode(utf8.decode(clear));
  }
}

/// Durable account-scoped encrypted outbox. A completed stage() means a local
/// database transaction committed; it never claims a remote financial approval.
class FinancialVault extends ChangeNotifier {
  FinancialVault._(this.database, this.factory, this.path, this.codec,
      this.owner, this.role, this.origin);
  final Database database;
  final DatabaseFactory factory;
  final String path, owner, role, origin;
  final SembastCodec codec;
  static final _entries = stringMapStoreFactory.store('outbox');
  static final _meta = stringMapStoreFactory.store('metadata');
  static final _aliases = stringMapStoreFactory.store('contact_aliases');
  static final _blob = StoreRef<String, String>('image');
  bool suspended = false, _closed = false;
  Future<void>? _flushing;
  static String newId() {
    final r = Random.secure();
    final bytes = List<int>.generate(16, (_) => r.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final raw = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${raw.substring(0, 8)}-${raw.substring(8, 12)}-${raw.substring(12, 16)}-${raw.substring(16, 20)}-${raw.substring(20)}';
  }

  static Future<FinancialVault> open(
      {required String owner,
      required String role,
      required String origin,
      FlutterSecureStorage storage = const FlutterSecureStorage(),
      DatabaseFactory? factory,
      String? databasePath,
      SecretKey? testKey}) async {
    if (owner.isEmpty || !['merchant', 'customer'].contains(role))
      throw const FinancialVaultException('هوية الدفتر المحلي غير مؤكدة.');
    final identity = 'maqwati-financial-v1|$origin|$role|$owner';
    final hash = await Sha256().hash(utf8.encode(identity));
    final name =
        hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final dbFactory = factory ?? financialDatabaseFactory;
    final file = databasePath ?? await financialDatabasePath('$name.db');
    SecretKey? secret = testKey;
    if (secret == null) {
      final keyName = 'maqwati.financial.key.$name';
      final saved = await storage.read(key: keyName);
      if (saved != null) {
        secret = SecretKey(base64Decode(saved));
      } else {
        if (await dbFactory.databaseExists(file))
          throw const FinancialVaultException(
              'مفتاح الدفتر المحلي المحفوظ غير متاح. لن يُستبدل الملف أو تُحذف قيوده.');
        secret = await AesGcm.with256bits().newSecretKey();
        await storage.write(
            key: keyName, value: base64Encode(await secret.extractBytes()));
      }
    }
    final codec = SembastCodec(
        signature: 'maqwati-aes256gcm-v1',
        codec: _VaultCodec(secret, identity));
    final db = await dbFactory.openDatabase(file, codec: codec);
    return FinancialVault._(db, dbFactory, file, codec, owner, role, origin);
  }

  Future<Map<String, dynamic>?> snapshot() async =>
      _meta.record('snapshot').get(database);
  Future<void> saveSnapshot(Map<String, dynamic> value) async {
    await _meta.record('snapshot').put(database, value);
  }

  Future<void> saveRead(String key, Map<String, dynamic> value) async {
    await database.transaction((tx) async {
      final index = await _meta.record('read_cache_index').get(tx);
      final keys = (index?['keys'] as List? ?? [])
          .cast<String>()
          .where((k) => k != key)
          .toList()
        ..add(key);
      while (keys.length > 80)
        await _meta.record('read:${keys.removeAt(0)}').delete(tx);
      await _meta.record('read:$key').put(tx, value);
      await _meta.record('read_cache_index').put(tx, {'keys': keys});
    });
  }

  Future<Map<String, dynamic>?> cachedRead(String key) async =>
      _meta.record('read:$key').get(database);
  Future<List<Map<String, dynamic>>> pending() async =>
      (await _entries.find(database,
              finder: Finder(
                  filter: Filter.notEquals('state', 'acknowledged'),
                  sortOrders: [SortOrder('sequence')])))
          .map((r) => r.value)
          .toList();
  Future<List<Map<String, dynamic>>> visibleEntries() async => (await _entries
          .find(database, finder: Finder(sortOrders: [SortOrder('sequence')])))
      .map((r) => Map<String, dynamic>.from(r.value))
      .toList();
  Future<String> resolveContact(String id) async =>
      (await _aliases.record(id).get(database))?['server_id'] as String? ?? id;
  Future<void> reconcile(Set<String> contactIds, Set<String> requestIds) async {
    final rows = await _entries.find(database,
        finder: Finder(filter: Filter.equals('state', 'acknowledged')));
    await database.transaction((tx) async {
      for (final row in rows) {
        final response = row.value['response'] as Map;
        final id = response['operation_id'] ?? response['id'];
        if ((row.value['route'] == 'v1/merchant/contacts'
                ? contactIds
                : requestIds)
            .contains(id)) await _entries.record(row.key).delete(tx);
      }
    });
  }

  Future<Map<String, dynamic>?> entry(String id) async =>
      _entries.record(id).get(database);
  static Object? _canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.cast<String>().toList()..sort();
      return {for (final k in keys) k: _canonical(value[k])};
    }
    if (value is List) return value.map(_canonical).toList();
    return value;
  }

  Future<Map<String, dynamic>> stage(String route, Map<String, dynamic> body,
      {String? idempotencyKey}) async {
    if (suspended || _closed)
      throw const FinancialVaultException(
          'سجل الدخول بالحساب الموثق قبل إضافة قيود محلية.');
    final recordedAt = DateTime.now().toUtc().toIso8601String();
    final fingerprint = base64Encode((await Sha256()
            .hash(utf8.encode(jsonEncode([route, _canonical(body)]))))
        .bytes);
    final key = idempotencyKey ?? newId(), prior = await entry(key);
    if (prior != null) {
      if (prior['fingerprint'] != fingerprint)
        throw const FinancialVaultException(
            'مفتاح العملية مستخدم بقيم مختلفة؛ لم تتغير العملية المحفوظة.');
      return prior;
    }
    final id = newId(), payload = Map<String, dynamic>.from(body);
    String? blob;
    final photo = payload.remove('payment_receipt_base64');
    if (photo != null) {
      if (photo is! String || photo.length > 6666668)
        throw const FinancialVaultException(
            'صورة إشعار التسديد أكبر من الحد المسموح.');
      blob = id;
      final image =
          await factory.openDatabase('$path.image.$blob', codec: codec);
      try {
        await _blob.record('original').put(image, photo);
      } finally {
        await image.close();
      }
    }
    if (route != 'v1/merchant/contacts') payload['occurred_at'] ??= recordedAt;
    payload[route == 'v1/merchant/contacts'
        ? 'client_contact_id'
        : 'client_operation_id'] = id;
    final row = <String, dynamic>{
      'id': id,
      'key': key,
      'route': route,
      'body': payload,
      'blob': blob,
      'state': 'queued',
      'created_at': recordedAt,
      'owner': owner,
      'role': role,
      'fingerprint': fingerprint,
    };
    var saved = row;
    await database.transaction((tx) async {
      final existing = await _entries.record(key).get(tx);
      if (existing != null) {
        if (existing['fingerprint'] != fingerprint)
          throw const FinancialVaultException(
              'مفتاح العملية مستخدم بقيم مختلفة.');
        saved = existing;
        return;
      }
      final clock = await _meta.record('outbox_clock').get(tx);
      final sequence = (clock?['sequence'] as int? ?? 0) + 1;
      row['sequence'] = sequence;
      await _meta.record('outbox_clock').put(tx, {'sequence': sequence});
      await _entries.record(key).put(tx, row);
    });
    if (!identical(saved, row) && blob != null)
      await factory.deleteDatabase('$path.image.$blob');
    notifyListeners();
    return saved;
  }

  Future<void> retry(String key) async {
    final row = await entry(key);
    if (row == null) return;
    await _entries
        .record(key)
        .update(database, {'state': 'queued', 'error': null});
    notifyListeners();
  }

  Future<void> flush(
      Future<Map<String, dynamic>> Function(
              String route, Map<String, dynamic> body, String key)
          send) async {
    if (_closed || suspended) return;
    final active = _flushing;
    if (active != null) return active;
    final work = _flush(send);
    _flushing = work;
    try {
      await work;
    } finally {
      if (identical(_flushing, work)) _flushing = null;
    }
  }

  Future<void> _flush(
      Future<Map<String, dynamic>> Function(
              String, Map<String, dynamic>, String)
          send) async {
    while (!suspended && !_closed) {
      final rows = await _entries.find(database,
          finder: Finder(
              filter: Filter.equals('state', 'queued'),
              sortOrders: [SortOrder('sequence')],
              limit: 1));
      if (rows.isEmpty || suspended || _closed) return;
      final row = rows.first.value,
          key = row['key'] as String,
          route = row['route'] as String;
      if (row['owner'] != owner || row['role'] != role)
        throw const FinancialVaultException(
            'هوية قيد محلي غير مطابقة لهذا الحساب.');
      final payload = Map<String, dynamic>.from(row['body'] as Map);
      final contact = payload['contact_id'];
      if (contact is String) {
        final alias = await _aliases.record(contact).get(database);
        if (alias != null) payload['contact_id'] = alias['server_id'];
      }
      final blob = row['blob'];
      if (blob != null) {
        final image =
            await factory.openDatabase('$path.image.$blob', codec: codec);
        try {
          final data = await _blob.record('original').get(image);
          if (data == null)
            throw const FinancialVaultException(
                'صورة قيد محلي لم تعد متاحة. لم يُحذف القيد.');
          payload['payment_receipt_base64'] = data;
        } finally {
          await image.close();
        }
      }
      if (suspended || _closed) return;
      final response = await send(route, payload,
          key); // caller classifies network vs business failures
      await database.transaction((tx) async {
        if (route == 'v1/merchant/contacts') {
          final serverId = response['id'] ?? response['contact_id'];
          if (serverId is! String)
            throw const FinancialVaultException(
                'لم يُؤكد معرف العميل من الخادم.');
          await _aliases
              .record(row['id'] as String)
              .put(tx, {'server_id': serverId});
        }
        final warning = response['credit_warning'];
        if (warning is Map) {
          final saved = await _meta.record('credit_warnings').get(tx);
          final items = (saved?['items'] as List? ?? [])
              .where((w) => w['id'] != row['id'])
              .toList();
          items.add({
            'id': row['id'],
            'currency': warning['currency'],
            'limit_amount': warning['limit_amount'],
            'projected_balance': warning['projected_balance']
          });
          await _meta.record('credit_warnings').put(tx,
              {'items': items.reversed.take(20).toList().reversed.toList()});
        }
        await _entries.record(key).update(tx, {
          'state': 'acknowledged',
          'response': response,
          'acknowledged_at': DateTime.now().toUtc().toIso8601String()
        });
      });
      if (blob != null) await factory.deleteDatabase('$path.image.$blob');
      notifyListeners();
    }
  }

  Future<void> markReview(String key, String message) async {
    await _entries
        .record(key)
        .update(database, {'state': 'needs_review', 'error': message});
    notifyListeners();
  }

  Future<List<Map<String, dynamic>>> creditWarnings() async =>
      ((await _meta.record('credit_warnings').get(database))?['items']
                  as List? ??
              [])
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
  Future<void> dismissCreditWarning(String id) async {
    await database.transaction((tx) async {
      final value = await _meta.record('credit_warnings').get(tx);
      await _meta.record('credit_warnings').put(tx, {
        'items': (value?['items'] as List? ?? [])
            .where((w) => w['id'] != id)
            .toList()
      });
    });
    notifyListeners();
  }

  Future<void> stageDiagnostic(Map<String, dynamic> metadata) async {
    if (suspended || _closed) return;
    if (metadata.keys.any((k) =>
        !{'kind', 'screen', 'platform', 'release', 'duration_ms'}.contains(k)))
      return;
    await database.transaction((tx) async {
      final saved = await _meta.record('diagnostics').get(tx);
      final items = (saved?['items'] as List? ?? [])
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
      if (items.any((e) =>
          e['kind'] == metadata['kind'] && e['screen'] == metadata['screen']))
        return;
      if (items.length >= 20) items.removeAt(0);
      items.add({...metadata, 'event_id': newId()});
      await _meta.record('diagnostics').put(tx, {'items': items});
    });
  }

  Future<void> flushDiagnostics(
      Future<void> Function(Map<String, dynamic>) send) async {
    if (suspended || _closed) return;
    final saved = await _meta.record('diagnostics').get(database);
    for (final raw in saved?['items'] as List? ?? []) {
      if (suspended || _closed) return;
      final row = Map<String, dynamic>.from(raw as Map);
      await send(row);
      await database.transaction((tx) async {
        final current = await _meta.record('diagnostics').get(tx);
        final items = (current?['items'] as List? ?? [])
            .where((e) => e['event_id'] != row['event_id'])
            .toList();
        await _meta.record('diagnostics').put(tx, {'items': items});
      });
    }
  }

  Future<void> suspend() async {
    suspended = true;
  }

  Future<void> close() async {
    suspended = true;
    try {
      await _flushing;
    } catch (_) {/* The unacknowledged record remains durable. */}
    _closed = true;
    await database.close();
    super.dispose();
  }
}
