import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'screens/session_gate.dart';
import 'services/client_diagnostics.dart';
import 'services/device_identity.dart';
import 'services/identity_session_client.dart';
import 'services/session_store.dart';
import 'theme/app_theme.dart';
import 'theme/account_appearance.dart';

export 'screens/merchant_app_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  ClientDiagnostics.instance.install();
  SessionStore.instance = SecureSessionStore();
  DeviceIdentityStore.instance = SecureDeviceIdentityStore();
  runApp(const QatLinkApp(appearanceStore: SecureAppearanceStore()));
}

class QatLinkApp extends StatefulWidget {
  const QatLinkApp(
      {super.key,
      this.sessionStore,
      this.sessionClient,
      this.deviceStore,
      this.appearanceStore});

  final SessionStore? sessionStore;
  final IdentitySessionClient? sessionClient;
  final DeviceIdentityStore? deviceStore;
  final AppearanceStore? appearanceStore;

  @override
  State<QatLinkApp> createState() => _QatLinkAppState();
}

class _QatLinkAppState extends State<QatLinkApp> {
  ThemeMode _themeMode = ThemeMode.light;
  late final _appearance = AccountAppearance(
    widget.appearanceStore ?? MemoryAppearanceStore(),
  );

  @override
  void dispose() {
    _appearance.dispose();
    super.dispose();
  }

  void _toggleTheme() {
    setState(() {
      _themeMode =
          _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppearanceScope(
        appearance: _appearance,
        child: ListenableBuilder(
            listenable: _appearance,
            builder: (context, _) => MaterialApp(
                  title: 'مقوتي لينك',
                  debugShowCheckedModeBanner: false,
                  theme: AppTheme.build(dark: false, pink: _appearance.pink),
                  darkTheme: AppTheme.build(dark: true, pink: _appearance.pink),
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
                )));
  }
}
