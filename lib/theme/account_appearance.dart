import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../services/identity_session_client.dart';

abstract class AppearanceStore {
  Future<bool?> read(String accountKey);
  Future<void> write(String accountKey, bool pink);
}

class MemoryAppearanceStore implements AppearanceStore {
  final _entries = <String, bool>{};

  @override
  Future<bool?> read(String accountKey) async => _entries[accountKey];

  @override
  Future<void> write(String accountKey, bool pink) async {
    _entries[accountKey] = pink;
  }
}

/// Only the palette is stored. Neither the registration answer nor a phone,
/// PIN or session token is retained in the appearance store.
class SecureAppearanceStore implements AppearanceStore {
  const SecureAppearanceStore();
  static const _storage = FlutterSecureStorage();

  String _key(String accountKey) =>
      'maqwati.appearance.v1.${base64Url.encode(utf8.encode(accountKey))}';

  @override
  Future<bool?> read(String accountKey) async =>
      switch (await _storage.read(key: _key(accountKey))) {
        'pink' => true,
        'blue' => false,
        _ => null,
      };

  @override
  Future<void> write(String accountKey, bool pink) =>
      _storage.write(key: _key(accountKey), value: pink ? 'pink' : 'blue');
}

class AccountAppearance extends ChangeNotifier {
  AccountAppearance(this._store);
  final AppearanceStore _store;
  final _cache = <String, bool>{};
  String? _account;
  bool _pink = false;
  int _revision = 0;
  Future<void> _writes = Future.value();
  bool get pink => _pink;
  bool get hasAccount => _account != null;

  Future<void> activate(
    IdentitySession session, {
    bool? registrationPink,
    required bool Function() mayApply,
  }) async {
    final revision = ++_revision;
    final key = jsonEncode([session.role, session.id]);
    var saved = _cache[key];
    if (saved == null) {
      try {
        saved = await _store.read(key).timeout(const Duration(seconds: 1));
      } on Exception {
        // Storage failure must never block access to the authenticated account.
      }
    }
    if (revision != _revision || !mayApply()) return;
    _account = key;
    _pink = saved ?? registrationPink ?? false;
    if (saved == null && registrationPink != null) _remember(key, _pink);
    notifyListeners();
  }

  void select(bool pink) {
    final key = _account;
    if (key == null) return;
    final changed = pink != _pink;
    _pink = pink;
    _remember(key, pink);
    if (changed) notifyListeners();
  }

  void _remember(String key, bool pink) {
    _cache[key] = pink;
    _writes = _writes.then((_) async {
      try {
        await _store.write(key, pink);
      } on Exception {
        // The in-process preference remains usable if storage is unavailable.
      }
    });
  }

  void clear() {
    _revision++;
    _account = null;
    _pink = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _revision++;
    super.dispose();
  }
}

class AppearanceScope extends InheritedNotifier<AccountAppearance> {
  const AppearanceScope({
    super.key,
    required AccountAppearance appearance,
    required super.child,
  }) : super(notifier: appearance);

  static AccountAppearance? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;

  static AccountAppearance? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}
