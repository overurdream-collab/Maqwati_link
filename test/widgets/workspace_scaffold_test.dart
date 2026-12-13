import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/widgets/app_chrome.dart';
import 'package:qat_link/widgets/workspace_scaffold.dart';

void main() {
  late GlobalKey<NavigatorState> navigator;
  Future<void> mount(WidgetTester tester, {bool customer = false}) async {
    navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: WorkspaceScaffold(
        navigatorKey: navigator,
        bottomBar: customer
            ? AppBottomBar.customer(
                selectedIndex: 0,
                onSelect: (_) {
                  navigator.currentState!.popUntil((r) => r.isFirst);
                })
            : AppBottomBar(
                selectedIndex: 0,
                onAdd: () {},
                onSelect: (_) {
                  navigator.currentState!.popUntil((r) => r.isFirst);
                }),
        page: ListView.builder(
          key: const Key('long_list'),
          itemCount: 80,
          itemBuilder: (_, i) => SizedBox(height: 70, child: Text('row $i')),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  double height(WidgetTester tester) => tester
      .getSize(find.byKey(const Key('workspace_bottom_visibility')))
      .height;

  for (final customer in [false, true]) {
    testWidgets(
        'persistent navigation, nested back and destination reset: $customer',
        (tester) async {
      await mount(tester, customer: customer);
      for (var depth = 1; depth <= 2; depth++) {
        navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(appBar: AppBar(title: Text('depth $depth'))),
        ));
        await tester.pumpAndSettle();
        expect(find.byType(AppBottomBar), findsOneWidget);
        expect(height(tester), 84);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(navigator.currentState!.canPop(), isTrue);
      await tester
          .tap(find.byKey(Key('${customer ? 'customer' : 'merchant'}_nav_0')));
      await tester.pumpAndSettle();
      expect(navigator.currentState!.canPop(), isFalse);
      expect(find.byKey(const Key('long_list')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'vertical scrolling hides, reverse restores, short end does not oscillate',
      (tester) async {
    await mount(tester);
    await tester.drag(
        find.byKey(const Key('long_list')), const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(height(tester), 0);
    await tester.drag(find.byKey(const Key('long_list')), const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(height(tester), 84);
    await tester.fling(
        find.byKey(const Key('long_list')), const Offset(0, -7000), 10000);
    await tester.pumpAndSettle();
    expect(height(tester), 0);
    await tester.pump(const Duration(seconds: 1));
    expect(height(tester), 0);
    await tester.drag(find.byKey(const Key('long_list')), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(height(tester), 84);
  });

  testWidgets(
      'horizontal pager, keyboard, deep route and short page remain usable',
      (tester) async {
    await mount(tester);
    navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => PageView(children: [
        const Center(child: Text('first')),
        const Center(child: Text('second')),
      ]),
    ));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(-450, 0));
    await tester.pumpAndSettle();
    expect(height(tester), 84);
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.pumpAndSettle();
    expect(height(tester), 0);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(height(tester), 84);
    navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => ListView(children: const [Text('short')]),
    ));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(height(tester), 84);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'hidden navigation is excluded from accessibility and routes reveal it',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await mount(tester);
    expect(find.bySemanticsLabel('إضافة سريعة'), findsOneWidget);
    await tester.drag(
        find.byKey(const Key('long_list')), const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(
        tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!
            .toStringDeep(),
        isNot(contains('إضافة سريعة')));
    navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => const Center(child: Text('child')),
    ));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('إضافة سريعة'), findsOneWidget);
    semantics.dispose();
  });

  for (final customer in [false, true]) {
    for (final dark in [false, true]) {
      for (final pink in [false, true]) {
        testWidgets(
            'shared chrome 320px / 2x text: customer=$customer dark=$dark pink=$pink',
            (tester) async {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(MaterialApp(
            theme: AppTheme.build(dark: dark, pink: pink),
            home: MediaQuery(
              data: const MediaQueryData(
                  size: Size(320, 568), textScaler: TextScaler.linear(2)),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: Scaffold(
                    body: Column(children: [
                  AppTopBar(
                      isDark: dark,
                      accountName: 'اسم حساب طويل للاختبار',
                      onThemeTap: () {},
                      onSettingsTap: () {},
                      onNotificationsTap: () {}),
                  const Spacer(),
                  customer
                      ? AppBottomBar.customer(
                          selectedIndex: 0, onSelect: (_) {})
                      : AppBottomBar(
                          selectedIndex: 0, onSelect: (_) {}, onAdd: () {}),
                ])),
              ),
            ),
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(tester.getSize(find.byType(AppSquareIconButton).first),
              const Size(48, 48));
          for (final button in find.byType(AppSquareIconButton).evaluate()) {
            final scope = find.byWidget(button.widget);
            final material = tester.widget<Material>(find.descendant(
                of: scope, matching: find.byType(Material)));
            final ripple = tester.widget<InkWell>(find.descendant(
                of: scope, matching: find.byType(InkWell)));
            expect(material.shape, isA<CircleBorder>());
            expect(material.clipBehavior, Clip.antiAlias);
            expect(ripple.customBorder, isA<CircleBorder>());
            expect(tester.getSize(scope), const Size(48, 48));
          }
          expect(tester.getSize(find.byType(AppBottomBar)).height,
              closeTo(110.4, .01));
        });
      }
    }
  }
}
