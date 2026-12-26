# Interactive applications

Apply the additive migration in docs/sql/interactive-runtime.sql in a single transaction on the reviewed form designer schema. It adds nullable fields to two private, metered tables. No migrations of existing applications, new credentials or changes to group availability are required. Keep direct table access revoked.

The setup projection reserves one long-text field to show the application path on the existing receipt contract. Publication checks the exact design revision and binds an immutable definition to the rule version. The attachment plan lists the union of document slots with zero minimums. The interactive evaluator enforces actual visible minimums on advance, correction and final submission. The existing file command still verifies the complete transfer ledger. Superseded drafts cannot advance. Staff must be in review and authorized for that group. Answer corrections preserve the submitted path, document requirements, previous answers and receipt. A pending request blocks final decisions.

Use Node 24, esbuild 0.25.12 and Miniflare 4.20260730.0. From the backend root, supply the seven modules of the previous group session repair in a private directory named release.

```sh
node --test tests/interactive-runtime.test.ts tests/device-continuity.test.ts tests/form-design.test.ts tests/intake-policy*.test.ts
(cd release && sha256sum -c ../deployment/group-session-repair/SHA256SUMS)
esbuild deployment/interactive-runtime/intake-entry.mjs --bundle --platform=node --format=esm --external:./subscriptions-entry.mjs --outfile=release/intake-entry.mjs
(cd release && sha256sum -c ../deployment/interactive-runtime/SHA256SUMS)
node deployment/interactive-runtime/check.mjs release
```

Keep the same Worker runtime, entry point and bindings. Verify the deployed hashes before updating Pages. Never open a production group to run tests. If a rollback is needed, pause affected admissions and preserve the schema and records. Restore the previous API and UI together only when no interactive applications require access.
