import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../services/device_identity.dart';
import '../services/identity_session_client.dart';
import '../services/maqwati_api_config.dart';
import '../services/session_store.dart';
import '../theme/account_appearance.dart';
import 'login_screen.dart';
import 'role_home_screen.dart';

/// Shows login immediately, then restores a previously stored session only
/// after issuer confirmation, or a transport outage for this saved identity.
/// An explicit authentication denial never enables offline restoration.
class SessionGate extends StatefulWidget {
  const SessionGate({
    super.key,
    required this.isDark,
    required this.onToggleTheme,
    this.store,
    this.client,
    this.deviceStore,
  });

  final bool isDark;
  final VoidCallback onToggleTheme;
  final SessionStore? store;
  final IdentitySessionClient? client;
  final DeviceIdentityStore? deviceStore;

  @override
  State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  late final SessionStore _store;
  http.Client? _ownedHttp;
  IdentitySessionClient? _client;
  IdentitySession? _session;

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? SessionStore.instance;
    _restore();
  }

  Future<void> _restore() async {
    final stored = await _store.read();
    if (!mounted || stored == null) return;

    var client = widget.client;
    if (client == null) {
      final origin = MaqwatiApiConfig.origin;
      if (origin == null) {
        await _store.clear();
        return;
      }
      _ownedHttp = http.Client();
      client = IdentitySessionClient(
        baseUri: origin,
        httpClient: _ownedHttp!,
        timeout: const Duration(seconds: 4),
      );
    }
    _client = client;
    try {
      final confirmed = await client.confirm(accessToken: stored.accessToken);
      final session = IdentitySession(
        accessToken: confirmed.accessToken,
        id: confirmed.id,
        role: confirmed.role,
        displayName: confirmed.displayName,
        refreshToken: stored.refreshToken,
      );
      await _activate(session);
    } on IdentitySessionException catch (failure) {
      if (failure.networkUnavailable) {
        await _activate(stored);
        return;
      }
      if (failure.statusCode != 401 && failure.statusCode != 403) return;
      final refreshToken = stored.refreshToken;
      if (refreshToken == null) {
        await _store.clear();
        return;
      }
      try {
        final deviceId =
            await (widget.deviceStore ?? DeviceIdentityStore.instance)
                .readOrCreate();
        final session = await client.refresh(
          refreshToken: refreshToken,
          deviceId: deviceId,
        );
        await _store.write(session);
        await _activate(session);
      } on IdentitySessionException catch (failure) {
        // A known authentication rejection cannot become offline authorization.
        // Retain storage on an outage, but require successful refresh to reopen.
        if (failure.statusCode == 401 || failure.statusCode == 403)
          await _store.clear();
      }
    }
  }

  Future<void> _activate(IdentitySession session) async {
    bool stillAtGate() => mounted && ModalRoute.of(context)?.isCurrent == true;
    // Do not replace the workspace or palette under an active login/OTP route.
    if (!stillAtGate()) return;
    await AppearanceScope.read(context)?.activate(session, mayApply: stillAtGate);
    if (stillAtGate()) setState(() => _session = session);
  }

  Future<void> _logout() async {
    final session = await _store.read() ?? _session;
    final client = _client;
    if (session != null && client != null) {
      try {
        await client.logout(
          accessToken: session.accessToken,
          refreshToken: session.refreshToken,
        );
      } on Exception {
        // Revocation is best effort; local clear still prevents reuse here.
      }
    }
    try {
      await _store.clear();
    } on Exception {
      // Continue to login even if secure storage is unavailable.
    }
    if (!mounted) return;
    AppearanceScope.read(context)?.clear();
    setState(() => _session = null);
  }

  @override
  void dispose() {
    _ownedHttp?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session != null) {
      return RoleHomeScreen(
        session: session,
        store: _store,
        onLoggedOut: _logout,
        usePremiumUi: true,
        isDark: widget.isDark,
        onToggleTheme: widget.onToggleTheme,
      );
    }
    return LoginScreen(
      isDark: widget.isDark,
      onToggleTheme: widget.onToggleTheme,
    );
  }
}
