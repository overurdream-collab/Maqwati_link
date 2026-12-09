import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/main.dart';
import 'package:qat_link/services/identity_session_client.dart';
import 'package:qat_link/services/session_store.dart';
import 'package:qat_link/theme/account_appearance.dart';
import 'package:qat_link/theme/app_theme.dart';
import 'package:qat_link/theme/premium_tokens.dart';
import 'package:qat_link/widgets/account_settings_sheet.dart';

const a = IdentitySession(accessToken: 'test', id: 'one', role: 'customer');
const b = IdentitySession(accessToken: 'test', id: 'two', role: 'merchant');
const sameIdOtherRole =
    IdentitySession(accessToken: 'test', id: 'one', role: 'merchant');

class DelayedAppearanceStore extends MemoryAppearanceStore {
  final pending = Completer<bool?>();
  @override
  Future<bool?> read(String accountKey) => pending.future;
}

void main() {
  test('registration default is saved per account; explicit blue stays chosen',
      () async {
    final store = MemoryAppearanceStore();
    final first = AccountAppearance(store);
    await first.activate(a, registrationPink: true, mayApply: () => true);
    expect(first.pink, isTrue);
    first.select(false);
    expect(first.pink, isFalse);
    await Future<void>.delayed(Duration.zero);
    first.dispose();
    final restored = AccountAppearance(store);
    addTearDown(restored.dispose);
    await restored.activate(a, registrationPink: true, mayApply: () => true);
    expect(restored.pink, isFalse);
    await restored.activate(b, registrationPink: true, mayApply: () => true);
    expect(restored.pink, isTrue);
    await restored.activate(sameIdOtherRole, mayApply: () => true);
    expect(restored.pink, isFalse);
    restored.clear();
    expect(restored.hasAccount, isFalse);
    expect(restored.pink, isFalse);
  });

  test('explicitly choosing the already visible blue counts as a choice',
      () async {
    final store = MemoryAppearanceStore();
    final first = AccountAppearance(store);
    await first.activate(a, mayApply: () => true);
    first.select(false);
    await Future<void>.delayed(Duration.zero);
    first.dispose();
    final restored = AccountAppearance(store);
    addTearDown(restored.dispose);
    await restored.activate(a, registrationPink: true, mayApply: () => true);
    expect(restored.pink, isFalse);
  });

  test('a delayed read cannot apply after leaving the account', () async {
    final store = DelayedAppearanceStore();
    final appearance = AccountAppearance(store);
    addTearDown(appearance.dispose);
    final read = appearance.activate(a, mayApply: () => true);
    appearance.clear();
    store.pending.complete(true);
    await read;
    expect(appearance.hasAccount, isFalse);
    expect(appearance.pink, isFalse);
  });

  testWidgets(
      'choosing female previews pink in signup; cancel leaves login blue',
      (tester) async {
    await tester.pumpWidget(QatLinkApp(
      sessionStore: MemorySessionStore(),
      appearanceStore: MemoryAppearanceStore(),
    ));
    final open = find.byKey(const Key('open_registration'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    final gender = find.byKey(const Key('register_profile_gender'));
    await tester.ensureVisible(gender);
    await tester.tap(gender);
    await tester.pumpAndSettle();
    await tester.tap(find.text('أنثى').last);
    await tester.pumpAndSettle();
    bool pinkAt(Finder node) => Theme.of(tester.element(node))
        .extension<PremiumVisualPalette>()!
        .feminineIdentity;
    expect(pinkAt(gender), isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(pinkAt(open), isFalse);
  });

  testWidgets('settings can pick pink in dark mode without turning off dark',
      (tester) async {
    final controller = AccountAppearance(MemoryAppearanceStore());
    addTearDown(controller.dispose);
    await controller.activate(a, mayApply: () => true);
    await tester.pumpWidget(AppearanceScope(
      appearance: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder: (_, __) => MaterialApp(
          theme: AppTheme.build(dark: true, pink: controller.pink),
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => AccountSettingsSheet.open(
                  context,
                  accountName: 'عميل تجريبي',
                  roleLabel: 'العميل',
                ),
                child: const Text('فتح الضبط'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('فتح الضبط'));
    await tester.pumpAndSettle();
    final palette = find.byKey(const Key('settings_color_palette'));
    await tester.tap(palette);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_select_pink')));
    await tester.pumpAndSettle();
    final themed = Theme.of(tester.element(palette));
    expect(themed.brightness, Brightness.dark);
    expect(themed.extension<PremiumVisualPalette>()!.feminineIdentity, isTrue);
    await tester.tap(palette);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_select_blue')));
    await tester.pumpAndSettle();
    expect(controller.pink, isFalse);
    expect(Theme.of(tester.element(palette)).brightness, Brightness.dark);
  });
}
