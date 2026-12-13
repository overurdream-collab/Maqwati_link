# Isolated financial cycle acceptance

This fixture is test-only. Production `lib/main.dart` never loads it. It creates a randomly named disposable PostgreSQL container, synthetic accounts and an RSA issuer accepted by the normal finance verifier. Every actor uses a separate browser context and encrypted IndexedDB vault. No production URL, bank, SMS or Telegram credentials are accepted.

From the repository root, with Flutter, Node 22, Docker, Chromium and the Playwright dependency in `qa/admin` installed:

```sh
flutter pub get
flutter build web --release --no-pub --no-wasm-dry-run --no-web-resources-cdn --target qa/financial/main.dart --output .audit/financial-cycle/web
node qa/financial/run.mjs
```

`run.mjs` owns a fresh fixture on a random loopback port and removes its container when the checks finish. It records screenshots, redacted synthetic fixture results and timings under the ignored `.audit/financial-cycle` directory. UI actions use Flutter accessibility controls. The lost-response simulation drops the HTTP response **after** the actual database commit; subsequent retry must retain the same key and produce one posting.

To run the separate merchant account regression after building the same web target:

```sh
FINANCIAL_UI_SUITE=merchant-account node qa/financial/run.mjs
```

It keeps the merchant customer list open during a customer's approval, checks there is one account before and after the transition, and records a debt and a payment from that account. The debt stays out of both balances until the customer approves it; the merchant-confirmed receipt posts once without customer approval and appears in both balances. Uses fresh synthetic PostgreSQL data and is not Android/SMS acceptance.

The API-offline reload test leaves static application assets and the synthetic session bootstrap reachable, while rejecting financial HTTP calls. It verifies vault persistence and replay; it does not establish first-time offline signup, native Android cold launch, SMS delivery, production disk speed or real mobile network latency.

The separate server test `server/test/phase_one_e2e.integration.test.mjs` runs the actual identity issuer and its own database through signup, the financial proxy and logout. Only its SMS proof delivery is simulated.

For all server checks, SQL guards and backup/restore:

```sh
node server/scripts/verify-isolated.mjs
```

For the large synthetic ledger and concurrent authenticated finance requests, run separately from Flutter/browser workloads:

```sh
node server/scripts/financial-scale.mjs
```

The default is two million original source records and corresponding approved ledger postings. Its PostgreSQL data directory is RAM-backed, WAL uses a separate disposable disk volume, and fsync is enabled; report it as a local scalability check, never as production disk or device performance.
