# Intake availability release

This production release builds on the [manual-only API](../manual-only/). Keep the six existing modules byte-for-byte and add the policy entry as the main module. Keep the existing runtime, rate limits and nonpayment bindings. No new credentials are needed.

1. Run the database and Worker tests below. The database exercise uses temporary PGlite tables, a synthetic actor and a stub scheduler. It tests both draft and submission transitions but cannot simulate independent PostgreSQL sessions.
2. Apply the [migration](../../docs/sql/group-intake-policy.sql) once in a transaction on the existing schema with pg_cron. It preserves existing group settings, actor checks and role gates. Verify the closing job runs and anonymous callers lack access.
3. Using esbuild 0.25.12 and a private export of the six production modules, run the commands below from the repository root. Never commit a production export.
4. Compare the staged runtime and every binding against the existing manual-only release. Route traffic only when the seven hashes match. Verify the API before deploying Pages.

```sh
node --test tests/intake-policy*.test.ts
node deployment/manual-only/verify.mjs --check ./release
esbuild deployment/intake-policy/intake-entry.mjs --bundle --platform=node --format=esm --external:./subscriptions-entry.mjs --outfile=release/intake-entry.mjs
(cd release && sha256sum -c ../deployment/intake-policy/SHA256SUMS)
```

## Enforcement

Only a live Owner or Manager may read the policy, and writes require the expected paused group revision. A file group still requires the existing owner, plan and destination checks for opening. No policy row means always open when enabled. A future schedule enables the group but blocks applicant access outside the half-open Manila window. The minute job only pauses expired enabled groups. Pause always wins. The draft commands lock the group before a receipt is issued. Limited intake takes the last place and pauses in the same transaction. Submission counts reset on publication of a new form version, not on a pause, decision, or eligibility change.

For recovery, pause affected groups and keep the database guards, counters and schedule job intact. Roll back the UI before reverting the Worker to the verified manual-only version. Recheck the group revision and policy before resuming. Do not restore retired billing modules.
