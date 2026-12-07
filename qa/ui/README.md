# Merchant/customer interface verification

Reuse the isolated financial fixture. It uses synthetic signed sessions, independent browser contexts and a disposable PostgreSQL database, never live identities.

From the repository root, after installing Flutter, Node, Docker, Playwright in qa/admin and Chromium:

~~~sh
flutter pub get
flutter build web --release --no-pub --no-wasm-dry-run --no-web-resources-cdn --target qa/financial/main.dart --output .audit/financial-cycle/web
FINANCIAL_UI_SUITE=ui node qa/financial/run.mjs
node qa/financial/run.mjs
flutter test test/screens/ui_layout_audit_test.dart test/widgets/workspace_scaffold_test.dart test/screens/shell_navigation_integration_test.dart
~~~

Set CHROMIUM_PATH if the Chromium binary is outside /usr/bin/chromium. Both browser commands own a fresh fixture and clean up their own container; a preexisting database is not touched.

The UI suite checks both real shells at widths 320 and 430, four palette/brightness combinations, each main destination, theme buttons, notifications, vertical navigation visibility, quick-add menu and nested account/ledger/settings routes. The financial suite then checks actual posting/approvals/replay/currencies through the changed navigation.

The Flutter layout matrix scrolls the root tabs at text scales 1.0, 1.5 and 2.0, stopping at each list's end. Separate tests cover system back, destination stack reset, horizontal swipe, keyboard visibility, short lists, semantics and 48px header targets. App routes use one WorkspaceScaffold; dialogs and external system surfaces remain modal.

The test-only web entry point accepts dark=1, pink=1 and textScale=1.5; these parameters do not modify production lib/main.dart or its authentication. Generated results/screenshots live in ignored .audit/ui-review. The CI workflow mobile-web-ui.yml repeats both browser suites and attaches synthetic evidence for seven days.

A web browser or widget test does not establish Android keyboard, system bars, native media picker/printing, TalkBack or GPU/device performance. Those remain device acceptance checks.
