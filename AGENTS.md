# Working on Maqwati Link

Read `docs/handover/START_HERE_AR.md`, `docs/IMPLEMENTATION_STATUS_AR.md`, and the feature's current decision document before changing behavior. The current user instructions take precedence. Historical documents describe their dated revision, not the current release.

## Required handover discipline

- Record every meaningful development step in `docs/handover/steps/`, using `STEP_TEMPLATE_AR.md`. Record the requirement, before/after behavior, affected files, rationale, financial/security impact, actual validation, unresolved items and the exact next action.
- Maintain `docs/handover/PROGRESS.json`, the relevant feature reference and `docs/IMPLEMENTATION_LOG.md` in the same change. Update the status/index/runbook when their facts change. A meaningful step is an investigation, implementation, verification, decision or delivery milestone; do not dump raw tool transcripts.
- Distinguish implemented, locally tested, CI tested, device tested, deployed and pilot approved. Attach each result to the tested commit, command/test file and evidence. Never assign an earlier commit's successful checks to a new head.
- Preserve dated evidence and identify documents superseded by newer decisions. Do not invent past dates, missing test outcomes or product rules. Ask the owner about an unresolved business rule while continuing independent work.
- Keep secrets, live phone numbers, customer financial details and unredacted logs out of docs, fixtures and Git. State configuration variable names and secure setup locations instead.
- Before handover, provide the branch/PR, clean-worktree status, dependency/migration order, known blockers, exact resume commands and acceptance evidence. Run `python3 scripts/check_handover_docs.py` and the relevant change gate.

## Financial invariants

Keep YER/SAR/USD independent and use exact decimal values. Pending/rejected requests never affect approved balances. Relationship and transaction consent are independent. The customer sends payments only after an approved relationship. Optional delegation covers future merchant debts only. Preserve original recording dates, immutable actors, idempotency, unsent encrypted outbox records and tenant isolation. Read `docs/financial-cycle/DECISIONS_AR.md` for the approved details.

Use isolated synthetic databases for verification; the manifest is `server/scripts/isolated-migrations.mjs`. A test fixture, debug APK, local benchmark or successful CI does not establish production/device/SMS/Telegram readiness. Respect the user's existing authorization; do not add redundant approval steps.
