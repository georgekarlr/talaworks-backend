# Disposable billing execution boundary and transaction protocol
2026-12-13. Review-only, not a production adapter or deployment.
## Baseline and goal
[Backend CI 49093685994](https://github.com/georgekarlr/talaworks-backend/actions/runs/49093685994), 01a6331b2c687172314d27794861bcbe6032865e, verified 506 Node tests per runtime, 82 Python tests, 81-source PG17 checkpoint and revocation-first race. [Frontend CI 49087404496](https://github.com/georgekarlr/talaworks/actions/runs/49087404496) verified 161 tests. Preserve all earlier SQL pins and runs.
## Before / after, cause / solution
Before: private owner-only database routines and injected service port; no proof restricted execution role can project only scoped data. After: rollback-only native fixture creates a NOLOGIN restricted test role and temporary guarded API schema; role can invoke only account discovery, quote projection and nonpayable invoice receipt, cannot read private billing or identity/auth tables or call underlying functions. All additions and draft rows roll back before original races. No new production roles, policies, grants or credentials. Guard requires the synthetic bootstrap session and explicit fixture role plus serializable scratch context. This is a privilege-separation experiment, not final least-privilege runtime design: wrapper owner is the scratch installer and the bootstrap is superuser. Do not reuse this role or wrapper in a hosted migration.
The synthetic TypeScript adapter composes with the existing service using injected fixture connections only; no pool factory, actual database connection, credential handling, external transport, or route registration. Fixed parameterized statements, initial scratch marker/endpoint/role check, serializable transaction, transaction-local canonical identity claims, strict projections before commit, rollback on failure, discard connection always, no auto retry. Classify denied, conflict, unavailable, unknown outcome; a lost commit response is unknown regardless of a later rollback response. No success until commit returns. Node tests use fake connections; native role fixture separately verifies actual SQL. They are not yet a connected end-to-end driver test.
```mermaid
flowchart TD
 A[Verified actor callback and strict command] --> S[Review service]
 S --> T[Injected fixture-only transaction protocol]
 T --> G[Scratch guard and serializable transaction]
 G --> R[Restricted NOLOGIN role]
 R --> F[Scoped temporary wrapper]
 F --> P[Private reviewed billing tables]
 P --> Q[Exact nonpayable projection]
 Q --> C[Commit receipt or rollback/unknown]
```
## Specific implementation steps
1. Append exact-pinned rollback fixture to 81-source prefix, run independent 82-source mode, keep original 81 mode. Setup is the same committed synthetic data in isolated cluster; rollback fixture's role/schema and all drafts vanish before previous parallel regressions. Verify only three wrapper executes, no direct private ACL, canonical session mismatch, unrelated organization, exact quotation arithmetic, same-request replay, nonpayable draft and rollback cleanup. No live service. Account discovery returns at most 100 contract references for explicitly named active payer in scoped organization; historical contracts are review references, not current paid plans. New Python tests verify exact prefix, pin and cumulative budget.
2. Add fixture-only adapter, strict account discovery, bound parameters, committed transaction result and safe outcome classification. Seven synthetic Node tests cover service composition, guard, bad totals, rollback/conflict, unknown commit, cancellation and scoped receipt. Expected 513 Node tests/runtime, 84 Python tests and 82 native sources; pending CI.
3. Keep HTTP review route permanently 503. Existing frontend unavailable notice and user manual unchanged; no new visible behavior. Later native driver integration needs a separate genuinely least-privilege role, trusted credential-to-session binding, account/contract selection policy, and cancellation/unknown-outcome reconciliation. No production role or adapter activation.
4. Remaining concurrency cases: session deletion, staff changes while confirming, reverse-order revocation, membership and contract lifecycle. Existing D3 operational ledger verification remains independently pending. No provider, payment, capacity fulfillment, live migration, deployment or merge.
