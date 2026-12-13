import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/widgets/account_settings_sheet.dart';
import 'package:qat_link/widgets/maqwati_navigation.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    bool customer = false,
    bool actions = true,
    bool pink = false,
    double scale = 1,
    List<String>? calls,
  }) async {
    var dark = false;
    final seen = calls ?? <String>[];
    await tester.pumpWidget(StatefulBuilder(builder: (context, setState) {
      return MaterialApp(
        theme: AppTheme.build(dark: dark, pink: pink),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
              builder: (context) => FilledButton(
                    onPressed: () => AccountSettingsSheet.open(
                      context,
                      accountName: 'حساب اختبار لاسم طويل',
                      roleLabel: customer ? 'العميل' : 'تاجر',
                      phone: customer && actions ? 'رقم اختبار' : null,
                      address: customer && actions ? 'عنوان اختبار' : null,
                      onOpenCustomerCode:
                          customer && actions ? () => seen.add('qr') : null,
                      onOpenSubscriptions:
                          actions ? () => seen.add('plan') : null,
                      onOpenWorkspaces: actions ? () => seen.add('work') : null,
                      onOpenStaff:
                          !customer && actions ? () => seen.add('staff') : null,
                      onOpenFin08: !customer && actions
                          ? () => seen.add('ledger')
                          : null,
                      onOpenEngagement: actions ? () => seen.add('help') : null,
                      onLogout: actions ? () => seen.add('logout') : null,
                      onChangeTheme: () => setState(() => dark = !dark),
                    ),
                    child: const Text('فتح الضبط'),
                  )),
        ),
      );
    }));
    await tester.tap(find.text('فتح الضبط'));
    await tester.pumpAndSettle();
  }

  testWidgets('pilot settings destination is opt-in for both roles',
      (tester) async {
    const configured = String.fromEnvironment('MAQWATI_SUPPORT_PILOT_URL');
    for (final customer in [false, true]) {
      await open(tester, customer: customer);
      expect(find.byKey(const Key('settings_support_pilot')),
          configured.isEmpty ? findsNothing : findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
      'preview offers no unsupported or private action and opens read-only details',
      (tester) async {
    await open(tester, customer: true, actions: false);
    for (final key in [
      'settings_change_password',
      'settings_packages',
      'settings_staff',
      'settings_workspaces',
      'settings_open_fin08',
      'settings_logout',
      'settings_customer_contact_qr',
      'settings_engagement',
    ]) {
      expect(find.byKey(Key(key)), findsNothing);
    }
    expect(find.text('الحساب والعمل'), findsOneWidget);
    expect(find.text('تفضيلات التطبيق'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings_profile')));
    await tester.pumpAndSettle();
    expect(find.text('غير متاح'), findsNWidgets(2));
    expect(find.text('رقم اختبار'), findsNothing);
    expect(find.byKey(const Key('settings_profile_phone')), findsOneWidget);
    final phoneRow = find.byKey(const Key('settings_profile_phone'));
    expect(find.descendant(of: phoneRow, matching: find.byType(InkWell)),
        findsNothing);
    await tester.tap(find.byType(MaqwatiBackButton));
    await tester.pumpAndSettle();
    expect(find.text('الضبط'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('فتح الضبط'), findsOneWidget);
  });

  testWidgets('role-specific rows call their actual destinations once',
      (tester) async {
    for (final customer in [false, true]) {
      for (final (key, expected) in [
        ('settings_packages', 'plan'),
        ('settings_workspaces', 'work'),
        ('settings_engagement', 'help'),
        if (customer) ('settings_customer_contact_qr', 'qr'),
        if (!customer) ('settings_staff', 'staff'),
        if (!customer) ('settings_open_fin08', 'ledger'),
        ('settings_logout', 'logout'),
      ]) {
        final calls = <String>[];
        await open(tester, customer: customer, calls: calls);
        final tile = find.byKey(Key(key));
        await tester.scrollUntilVisible(tile, 160);
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(calls, [expected]);
        expect(find.text('فتح الضبط'), findsOneWidget);
      }
    }
  });

  testWidgets(
      'small RTL page supports large Arabic text and changes appearance in place',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await open(tester, customer: true, pink: true, scale: 2);
    expect(find.byKey(const Key('settings_staff')), findsNothing);
    final appearance = find.byKey(const Key('settings_appearance'));
    await tester.scrollUntilVisible(appearance, 130);
    await tester.ensureVisible(appearance);
    await tester.pumpAndSettle();
    expect(find.text('نهاري'), findsOneWidget);
    await tester.tap(appearance);
    await tester.pumpAndSettle();
    expect(find.text('ليلي'), findsOneWidget);
    expect(find.text('فتح الضبط'), findsNothing);
    expect(tester.takeException(), isNull);
    final profile = find.byKey(const Key('settings_profile'));
    await tester.scrollUntilVisible(profile, -145);
    await tester.ensureVisible(profile);
    await tester.pumpAndSettle();
    await tester.tap(profile);
    await tester.pumpAndSettle();
    expect(find.text('رقم اختبار'), findsOneWidget);
    expect(find.text('عنوان اختبار'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
