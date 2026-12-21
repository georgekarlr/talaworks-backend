# Backend reconciliation · 22 December 2026

**Review candidate only. Hold deployment.** The two histories are combined. The Worker packaging check still rejects both entrypoints. This review changed no production traffic, credentials, feature settings or databases.

## Source and scope

| Input | Commit |
| --- | --- |
| Default backend | [stage-1 at 26b5e40](https://github.com/georgekarlr/talaworks-backend/commit/26b5e40660337928530633d8a7d3141a064bad22) |
| Application readiness backend | [9886286](https://github.com/georgekarlr/talaworks-backend/commit/98862866fc5cfd3d4019bbbd8230717831982b5a) |
| Shared ancestor | [ef000ea](https://github.com/georgekarlr/talaworks-backend/commit/ef000ea788dc44ea2122a6a1af1e39e1efed2311) |
| Paired frontend | [64760f7](https://github.com/georgekarlr/talaworks/commit/64760f71ff2baf3d35c85ae5af31eda50cb58574) |

At review time, stage-1 had 115 commits beyond the common ancestor and the application readiness branch had 554. The three-way comparison found 268 paths changed only on stage-1, 600 changed only on the review side and 13 changed independently on both sides. All tracked paths from both parents are retained. The test workspace used the sources and fixtures required for local verification. Git tree comparisons cover the complete repositories.

## Resolution decisions

- **Identity and groups.** Preserve the device sign-in path. Bind renewal to the same principal, session, active native identity and issuer. Storage and checkout receive only the projected actor IDs. The organization detail response checks the selected organization and validates optional owner capacity. Synthetic sessions now supply the active identity fields returned by the identity SQL.
- **Pricing and billing.** Keep the read-only standard USD preview separate from annual PHP checkout. The preview grants no entitlement. Keep QR Ph as the sole annual payment method. No provider traffic was sent.
- **Storage.** Preserve the existing serving adapters and keep the additional workflow admission and destination selection modules isolated. Inventory keys cannot read objects. Readback keys cannot write or delete. Both paths refuse redirects. The request-bound and machine transfer adapters share a single RPC name inventory. Recovery operations remain separate from ordinary storage RPCs.
- **Workflow.** Retain the publication SQL correction, disposable persistence rehearsals and review-only storage modules. Preserve the exact capability envelope with inactive storage flags. No new storage endpoint was enabled.
- **Verification.** Retain the backend SQL and persistence checks from both branches. The two pre-existing push targets remain explicit. This branch has no automatic release.

## Verification evidence

| Local check | Result |
| --- | --- |
| Backend | 908 tests across 173 test files passed separately on Node 22.18.0 and 24.24.0, with zero skipped or cancelled. This includes two new tests for credential separation and session identity. |
| Application | The Pages contract, four Worker parity tests and the two-account integration test passed. |
| Chromium | The owner and applicant journey passed at 390 × 844 and 1440 × 900, including group revocation, receipt history and sign-out. Both mutation audits passed. The temporary runner used Playwright and a workspace-local audit file. |
| SQL | 89 ordered inputs passed on single-user PostgreSQL 16. The 17 workflow regressions passed on PGlite. The shell race hook and 14 synthetic prerequisite checks passed. These runs do not establish multi-session locking behavior. |
| Payment and storage simulation | QR Ph activation, renewal, recovery, late review, receipt upgrade and overage recovery passed with disposable data. |
| Additional browser journeys | Approval and release passed with acknowledgment confirmed, interrupted and disabled. Annual and storage purchases, interrupted checkout recovery and delayed receipt confirmation passed with the simulated provider. |

## Unresolved checks

**Worker package contents.** esbuild 0.25.12 built both Worker entrypoints and the 13 Worker test bundles. The [inactive billing check](../scripts/check-inactive-billing-bundle.mjs) rejected each real Worker graph with `INACTIVE_BILLING_BUNDLE_REVIEW_FAILED`. Repeating the builds on the unmodified readiness parent produced the same 13 billing inputs in each graph. The compatibility entry imports the annual owner service and exports the checkout reader. The canonical entry also includes the compatibility path. These dependencies bring checkout creation, reconciliation and other billing logic into the graph. The check disallows all TypeScript modules under the billing directory, regardless of runtime flags.

Keep this check in place. Isolate the approved annual billing boundary from the inactive Worker build, then rerun the actual package checks and verify both closed and authorized paths. No live payment behavior can be inferred from the local simulations.

**Backend types.** A supplementary TypeScript 7.1.2 check found 35 diagnostics, down from 37 on the readiness parent. Every remaining file, location and diagnostic code was present on that parent. Outstanding issues include missing runtime declarations, nullable storage and request state, and output receipt typing. This is an exploratory check. The repository does not define a backend type-check script.

```sh
tsc --noEmit --ignoreConfig --module nodenext --target es2023 \
  --allowImportingTsExtensions --skipLibCheck --types node --strictNullChecks true \
  src/{workers,storage,http,billing,domain}/*.ts
```

The local run pointed typeRoots at the disposable Node typings. Resolve the remaining diagnostics against the intended Worker toolchain before claiming a clean build.

**Operational evidence.** Protected hosted journeys, two-session database races, migration sequencing against a deployment snapshot, real storage transfers, provider delivery and rollback readiness remain unverified. No hosted acceptance or release approval is implied.
