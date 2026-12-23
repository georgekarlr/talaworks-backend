# Worker billing isolation and backend verification

22 December 2026 · Manila · Based on [backend reconciliation](https://github.com/georgekarlr/talaworks-backend/commit/13e38f3a516edfddf1db296fb414ab319650c981)

**Local verification passed. Deployment remains on hold.** Both inactive Worker graphs now pass the billing exclusion check. The strict backend TypeScript check passes on a clean install. This resolves the two source issues in the [reconciliation report](backend-reconciliation-2026-12-22.md).

## Packaging decision

The old compatibility entry imported the annual owner service, webhook receiver and private reader. The HTTP application also imported checkout validation directly. The canonical entry depended on compatibility, so both bundles included the same 13 billing modules even with checkout disabled.

The HTTP application now accepts an optional checkout command. Only the annual profile binds the command when the existing review and service checks pass. The compatibility and canonical profiles cannot acquire a command through configuration alone.

| Worker entry | Billing modules in local esbuild graph | Behavior |
| --- | ---: | --- |
| [Compatibility](../src/workers/compatibility-entry.ts) | 0 | Annual status stays read-only. No webhook receiver or payment reader. |
| [Canonical](../src/workers/canonical-production-entry.ts) | 0 | Uses the inactive API with separate storage controls. Graph verification only for this entry. |
| [Annual compatibility](../src/workers/annual-compatibility-entry.ts) | 13 | Keeps the gated QR Ph checkout, notification receiver and named reader. Built for local review only. |

**Do not replace a Worker that handles payment notifications or reader calls with the inactive artifact.** The review workflow packages only the inactive compatibility entry. Before a release, identify the current webhook destination and named service bindings, verify the intended target and rollback artifact, and keep checkout closed pending separate approval. This change creates no routes, service bindings or provider configuration in a hosted environment.

## Other fixes

- The Worker capability validator now accepts the explicit false approval publication flag returned by the HTTP server. It still accepts the older envelope and rejects active publication, unexpected flags and invalid values. This resolved a local 503 on capability discovery.
- Storage test sessions use the same synthetic active identity fields as the backend integration tests. Revocation and changed-session denials remain covered.
- Updated receipt types, connection and TLS checks, captured request state and admission handling. Dependency versions for TypeScript and Node and PostgreSQL types are locked. Runtime dependency versions are unchanged.

## Local results

| Check | Result |
| --- | --- |
| TypeScript 7.1.2 | Zero diagnostics across 320 TypeScript source and declaration files. The earlier exploratory check reported 35. The project includes JavaScript modules for inference and uses a narrow Node adapter declaration for platform imports. JavaScript behavior is tested separately. |
| Backend tests | 909 passed independently on Node 22.18.0 and 24.24.0. No skips or cancellations. |
| Builds | esbuild 0.25.12 built the three profiles and 13 test bundles. The original exclusion check passed before its coverage was extended to notification and reader imports. |
| Worker runtime | Miniflare 4.20260730.0 passed compatibility, annual isolation, read-only status, capability discovery, application routing, simulated private transfers, cleanup, concurrency, recovery and Durable Object checks. |
| Payments | Local QR Ph activation, owner checkout, closed checkout, renewal, retry, late review, receipt upgrade and overage recovery passed using synthetic provider responses and disposable data. |

## Repeating the checks

Use Node 22.18 or newer with a clean checkout. Keep optional platform packages installed for the TypeScript compiler.

```sh
npm ci --ignore-scripts
npm run typecheck
npm test
```

The [Workers review workflow](../.github/workflows/workers-review.yml) builds the profiles and runs the graph checks before the runtime suite. Local verification used its pinned tools and test fixtures. No hosted CI run, production traffic change, database migration, payment or physical file transfer was performed. Protected account acceptance, multi-session PostgreSQL tests and release authorization remain open.

## 23 December 2026 · Combined API review

The annual service calls the API through `AnnualCheckoutReader`. Replacing that API with the billing-free canonical profile would remove the service entrypoint and the PayMongo receiver. The [combined review profile](../src/workers/annual-storage-entry.ts) retains both and adds the same user-session file routes as the canonical profile. It uses one HTTP adapter. The annual and combined graphs each contain 13 billing modules. The two inactive graphs still contain zero.

The combined profile keeps checkout and file permissions independent. Enabling file access requires the existing release identifier, review flags, limiter, distinct keys, and a matching destination manifest. Unavailable file configuration leaves ordinary API and annual handling intact. Once a transfer is admitted, a failure cannot send it to another writer. Capability discovery preserves receipt lookup, applicant pages, received pages and repeat status only when the base API and route reviews both allow them.

The Workers review now runs on default-branch pushes. It checks all four module graphs and uses simulated identity, database and provider responses in the Worker runtime. The combined tests cover missing authorization, reservation, upload, receipt recovery without a second write, verified download and refusal of altered contents. They also check annual status and webhook routing with storage enabled and disabled.

Only the inactive compatibility build is packaged. The combined build stays in the test directory. No live release flags, service bindings or provider settings change. A live file transfer and an actual payment remain unverified by these tests.

## 23 December 2026 · Interrupted attachment recovery

The two storage review profiles previously resolved a physical destination before reading attachment status. A group with no currently eligible destination could lose access to its attachment list and cancellation action. Within a configured storage release, the Worker now routes attachment status, draft pages, submitted pages and unclaimed reservation cancellation through the caller's existing database permissions. Each request rechecks the same account and session. These routes have no object store access. Transfers and downloads still require an authorized destination.

The cancellation handler requires the [cancellation-only database contract](sql/hosted-cancellation-only-13d20d.sql). The database locks the draft and checks for prior attempts. The Worker checks that the reply belongs to the requested draft and that the reservation is gone before confirming cancellation. An interrupted transfer stays reserved until resolved. The API never repeats the transfer or deletes an object as part of this check.

The Worker suite exercises missing destinations, session changes, stale replies and conflicts. The disposable [private file check](../scripts/check-private-file-recovery.mjs) exercises the cancellation and status SQL bodies with synthetic accounts and verifies that only the unused reservation releases space. It does not install a migration or test production grants. The existing release gates still apply.
