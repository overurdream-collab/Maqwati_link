import 'device_identity.dart';
import 'identity_session_client.dart';
import 'session_store.dart';

/// Shares one refresh rotation across concurrent API requests in a workspace.
class IdentitySessionCoordinator {
  IdentitySessionCoordinator({
    required IdentitySession session,
    required this.client,
    required this.store,
    required this.deviceId,
  }) : _session = session;

  final IdentitySessionClient client;
  final SessionStore store;
  final Future<String> Function() deviceId;
  IdentitySession _session;
  Future<String>? _pending;
  bool _closed = false;

  IdentitySession get session => _session;
  Future<String> accessToken() async => _session.accessToken;

  Future<String> refreshAfterUnauthorized(String rejectedToken) async {
    if (_closed) throw const IdentitySessionException('انتهت الجلسة.');
    if (_session.accessToken != rejectedToken) return _session.accessToken;
    final pending = _pending;
    if (pending != null) return pending;
    final task = _refresh();
    _pending = task;
    try {
      return await task;
    } finally {
      if (identical(_pending, task)) _pending = null;
    }
  }

  Future<String> _refresh() async {
    final refreshToken = _session.refreshToken;
    if (refreshToken == null) {
      throw const IdentitySessionException(
          'انتهت الجلسة. سجّل الدخول من جديد.');
    }
    final next = await client.refresh(
      refreshToken: refreshToken,
      deviceId: await deviceId(),
    );
    if (_closed) {
      await client.logout(
          accessToken: next.accessToken, refreshToken: next.refreshToken);
      throw const IdentitySessionException('انتهت الجلسة.');
    }
    if (next.id != _session.id || next.role != _session.role) {
      throw const IdentitySessionException('هوية الجلسة غير متطابقة.');
    }
    _session = next;
    await store.write(next);
    return next.accessToken;
  }

  /// Prevent an in-flight refresh from resurrecting storage after logout.
  Future<void> stop() async {
    _closed = true;
    try {
      await _pending;
    } on Exception {/* logout still clears locally */}
  }

  static Future<String> storedDeviceId() =>
      DeviceIdentityStore.instance.readOrCreate();
}
