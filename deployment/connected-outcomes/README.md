# Connected groups and approval rules

Use the existing Worker module set for storage scope status. Preserve the live compatibility settings, flags, rate limiter, secrets and route. Only the intake entry changes. The new authenticated POST command has the same contract, origin and review gates as interactive applications.

1. Run the isolated fixtures with Node 24 and PGlite. Verify the previous private module set against its manifest before copying it to an empty release directory.
2. Build with esbuild 0.25.12. Verify every digest, then exercise the bundle with Miniflare.
3. Apply the connected outcomes SQL in a single transaction after interactive runtime. The migration checks the previous publisher, staff projection, correction policy and any installed quota triggers. It does not publish designs, accept links or change intake status.
4. Stage a version, compare all runtime settings and bindings, then deploy the Worker before Pages. Verify anonymous denial, signed reads, and unchanged group state. A code rollback can retain the new private tables. Preserve visit history and disable new source routes before reverting a client that already has users on the new workflow.

```sh
node --test tests/interactive-runtime.test.ts tests/connected-outcomes.test.mjs tests/intake-policy-worker.test.ts
(cd release && sha256sum -c ../deployment/storage-scope-status/SHA256SUMS)
esbuild deployment/connected-outcomes/intake-entry.mjs --bundle --platform=node --format=esm --external:./subscriptions-entry.mjs --outfile=release/intake-entry.mjs
(cd release && sha256sum -c ../deployment/connected-outcomes/SHA256SUMS)
node deployment/connected-outcomes/check.mjs release
```

Owner acceptance is version-specific and expires after 90 days. The source owner publishes an explicit terminal rule. The receiving group cannot have an onward link. The applicant confirms a new draft with no transferred content. The usual file and data admissions still run. A required continuation blocks closure until the linked visit is submitted. An informational result records a closed event with no decision. It cannot release approval documents. The test fixture supplies minimal implementations of predecessor commands for isolated tests. Verify both real identities and document release separately before opening a production workflow.
