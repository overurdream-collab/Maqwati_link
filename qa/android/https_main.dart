// QA-only; never used by lib/main.dart or an uploadable release.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/io_client.dart';
import 'package:qat_link/screens/role_home_screen.dart';
import 'package:qat_link/services/identity_session_client.dart';
import 'package:qat_link/services/session_store.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/services/fin08_api_client.dart';
import 'package:qat_link/services/fin13_ledger_gateway.dart';

const _pem = String.fromEnvironment('MAQWATI_DISPOSABLE_CA_PEM');
final _origin = Uri.parse('https://10.0.2.2:9443/');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (_pem.isEmpty) throw StateError('Disposable Android QA CA required');
  final ca = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificatesBytes(base64Decode(_pem));
  runApp(MaterialApp(
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: AppTheme.build(dark: false),
    home: _Start(ca: ca),
  ));
}

class _Start extends StatefulWidget {
  const _Start({required this.ca});
  final SecurityContext ca;
  @override
  State<_Start> createState() => _StartState();
}
class _StartState extends State<_Start> {
  bool busy = false;
  String status = 'Android isolated QA';
  IOClient? _client;
  @override
  void dispose() {
    _client?.close();
    super.dispose();
  }
  Future<void> _run(String actor) async {
    if (busy) return;
    setState(() { busy = true; status = 'Checking isolated HTTPS'; });
    final client = IOClient(HttpClient(context: widget.ca));
    _client?.close();
    _client = client;
    try {
      final response = await client.get(_origin.resolve('qa/session?actor=$actor'))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) throw StateError('Fixture session rejected');
      final account = jsonDecode(response.body) as Map<String,dynamic>;
      final role = actor == 'merchant' ? 'merchant' : 'customer';
      if (account['role'] != role) throw StateError('Unexpected fixture role');
      final session = IdentitySession(
        accessToken: account['token'] as String, id: account['id'] as String,
        role: role, displayName: account['name'] as String,
      );
      final ledger = await client.get(_origin.resolve('v1/financial/snapshot'), headers: {
        'authorization': 'Bearer ${session.accessToken}',
      }).timeout(const Duration(seconds: 20));
      if (ledger.statusCode != 200) throw StateError('Signed account not authorized');
      final data = jsonDecode(ledger.body) as Map<String,dynamic>;
      final currencies = (data['currencies'] as List).map((x) => x['currency']).toSet();
      if (data['scope'] != 'canonical_financial_cycle' || currencies.length != 3 ||
          !currencies.containsAll(['YER','SAR','USD'])) {
        throw StateError('Unexpected finance snapshot');
      }
      if (!mounted) return;
      final gateway = Fin08HttpClaimsGateway(baseUri: _origin, client: client,
          accessToken: () async => session.accessToken);
      setState(() { status='HTTPS snapshot PASS $role'; });
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RoleHomeScreen(
        session: session, gateway: gateway, usePremiumUi: true,
        ledgerGateway: role == 'customer' ? Fin13HttpLedgerGateway(gateway) : null,
        store: MemorySessionStore(), onLoggedOut: () => Navigator.of(context).pop(),
      )));
    } catch (_) {
      if (mounted) setState(() { status = 'Isolated HTTPS or finance failed'; });
    } finally {
      if (mounted) setState(() { busy = false; });
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(status),
      TextButton(onPressed: busy ? null : () => _run('merchant'), child: const Text('QA Merchant')),
      TextButton(onPressed: busy ? null : () => _run('linked'), child: const Text('QA Customer')),
    ]))),
  );
}
