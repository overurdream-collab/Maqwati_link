import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'screens/session_gate.dart';
import 'services/client_diagnostics.dart';
import 'services/device_identity.dart';
import 'services/identity_session_client.dart';
import 'services/session_store.dart';
import 'theme/app_theme.dart';

export 'screens/merchant_app_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  ClientDiagnostics.instance.install();
  SessionStore.instance = SecureSessionStore();
  DeviceIdentityStore.instance = SecureDeviceIdentityStore();
  runApp(const QatLinkApp());
}

class QatLinkApp extends StatefulWidget {
  const QatLinkApp(
      {super.key, this.sessionStore, this.sessionClient, this.deviceStore});

  final SessionStore? sessionStore;
  final IdentitySessionClient? sessionClient;
  final DeviceIdentityStore? deviceStore;

  @override
  State<QatLinkApp> createState() => _QatLinkAppState();
}

class _QatLinkAppState extends State<QatLinkApp> {
  ThemeMode _themeMode = ThemeMode.light;

  void _toggleTheme() {
    setState(() {
      _themeMode =
          _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'مقوتي لينك',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: _themeMode,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: SessionGate(
        isDark: _themeMode == ThemeMode.dark,
        onToggleTheme: _toggleTheme,
        store: widget.sessionStore,
        client: widget.sessionClient,
        deviceStore: widget.deviceStore,
      ),
    );
  }
}
