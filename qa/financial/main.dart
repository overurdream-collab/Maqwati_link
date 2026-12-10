// Test-only entry point. The normal lib/main.dart never loads this fixture.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:qat_link/screens/merchant_app_shell.dart';
import 'package:qat_link/screens/customer_app_shell.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/fin13_ledger_gateway.dart';
import 'package:qat_link/services/fin14_batch_gateway.dart';
import 'package:qat_link/services/fin15_amendment_gateway.dart';
import 'package:qat_link/services/offline/financial_vault.dart';
import 'package:qat_link/theme/app_theme.dart';

SemanticsHandle? semantics;
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  semantics = SemanticsBinding.instance.ensureSemantics();
  final actor = Uri.base.queryParameters['actor'] ?? 'merchant';
  final session = jsonDecode(
          (await http.get(Uri.base.resolve('/qa/session?actor=$actor'))).body)
      as Map<String, dynamic>;
  final vault = FinancialVault.open(
      owner: session['id'] as String,
      role: session['role'] as String,
      origin: Uri.base.origin);
  final gateway = Fin08HttpClaimsGateway(
      baseUri: Uri.base.resolve('/'),
      client: http.Client(),
      accessToken: () async => session['token'] as String,
      vault: vault);
  gateway.startOutbox();
  runApp(_Fixture(session: session, gateway: gateway));
}

class _Fixture extends StatefulWidget {
  const _Fixture({required this.session, required this.gateway});
  final Map<String, dynamic> session;
  final Fin08HttpClaimsGateway gateway;
  @override
  State<_Fixture> createState() => _FixtureState();
}

class _FixtureState extends State<_Fixture> {
  bool dark = Uri.base.queryParameters['dark'] == '1';
  final pink = Uri.base.queryParameters['pink'] == '1';
  @override
  Widget build(BuildContext context) => MaterialApp(
      theme: AppTheme.build(dark: false, pink: pink),
      darkTheme: AppTheme.build(dark: true, pink: pink),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(double.tryParse(
                      Uri.base.queryParameters['textScale'] ?? '') ??
                  1)),
          child: child!),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate
      ],
      home: _Home(
          session: widget.session,
          gateway: widget.gateway,
          isDark: dark,
          onToggleTheme: () => setState(() => dark = !dark)));
}

class _Home extends StatelessWidget {
  const _Home(
      {required this.session,
      required this.gateway,
      required this.isDark,
      required this.onToggleTheme});
  final Map<String, dynamic> session;
  final Fin08HttpClaimsGateway gateway;
  final bool isDark;
  final VoidCallback onToggleTheme;
  @override
  Widget build(BuildContext context) {
    final ledger = Fin13HttpLedgerGateway(gateway),
        amendments = Fin15HttpAmendmentGateway(gateway),
        batch = Fin14HttpBatchGateway(gateway);
    if (session['role'] == 'merchant')
      return MerchantAppShell(
          isDark: isDark,
          onToggleTheme: onToggleTheme,
          merchantId: session['id'] as String,
          accountName: session['name'] as String,
          gateway: gateway,
          ledgerGateway: ledger,
          amendmentGateway: amendments,
          batchGateway: batch);
    return CustomerAppShell(
        isDark: isDark,
        onToggleTheme: onToggleTheme,
        customerId: session['id'] as String,
        customerName: session['name'] as String,
        verifiedSession: true,
        claimsGateway: gateway,
        ledgerGateway: ledger,
        amendmentGateway: amendments,
        batchGateway: batch,
        bookingGateway: gateway);
  }
}
