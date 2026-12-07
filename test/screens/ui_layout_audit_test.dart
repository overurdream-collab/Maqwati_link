import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/screens/merchant_app_shell.dart';
import 'package:qat_link/screens/customer_app_shell.dart';
import 'package:qat_link/theme/app_theme.dart';

Future<void> auditScroll(WidgetTester tester, int tab) async {
  final vertical = find
      .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down)
      .hitTestable();
  if (vertical.evaluate().isEmpty) return;
  final errors = <Object>[];
  for (var i = 0; i < 20; i++) {
    await tester.drag(vertical.first, const Offset(0, -600));
    await tester.pumpAndSettle();
    final error = tester.takeException();
    if (error != null) errors.add(error);
    final position = tester.state<ScrollableState>(vertical.first).position;
    if (position.pixels >= position.maxScrollExtent - .5) break;
  }
  expect(errors, isEmpty, reason: 'tab $tab scrolled content');
  await tester.drag(vertical.first, const Offset(0, 120));
  await tester.pumpAndSettle();
}

void main() {
  for (final customer in [false, true]) {
    for (final width in [320.0, 430.0]) {
      for (final dark in [false, true]) {
        for (final pink in [false, true]) {
          for (final scale in [1.0, 1.5, 2.0]) {
            testWidgets(
                'all root tabs: customer=$customer width=$width dark=$dark pink=$pink scale=$scale',
                (tester) async {
              final handler = FlutterError.onError!;
              FlutterError.onError = (details) {
                FlutterError.dumpErrorToConsole(details, forceReport: true);
                handler(details);
              };
              addTearDown(() => FlutterError.onError = handler);
              tester.view.physicalSize = Size(width, 800);
              tester.view.devicePixelRatio = 1;
              addTearDown(tester.view.resetPhysicalSize);
              addTearDown(tester.view.resetDevicePixelRatio);
              await tester.pumpWidget(MaterialApp(
                theme: AppTheme.build(dark: dark, pink: pink),
                locale: const Locale('ar'),
                supportedLocales: const [Locale('ar'), Locale('en')],
                localizationsDelegates: const [
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: customer
                    ? CustomerAppShell(isDark: dark, onToggleTheme: () {})
                    : MerchantAppShell(isDark: dark, onToggleTheme: () {}),
              ));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              for (final index in customer ? [1, 2, 3, 4, 0] : [1, 3, 4, 0]) {
                await tester.tap(find.byKey(
                    Key('${customer ? 'customer' : 'merchant'}_nav_$index')));
                await tester.pumpAndSettle();
                expect(tester.takeException(), isNull, reason: 'tab $index');
                await auditScroll(tester, index);
              }
              if (!customer) {
                await tester.tap(find.byKey(const Key('merchant_quick_add')));
                await tester.pumpAndSettle();
                expect(tester.takeException(), isNull);
              }
            });
          }
        }
      }
    }
  }
}
