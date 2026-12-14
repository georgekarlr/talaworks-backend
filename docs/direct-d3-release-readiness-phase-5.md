# D3 release readiness — phase 5: transactional journal fixture

## Goals and decisions
Continue from 0ace9c699c3ff3414e3e53f732638cb3e8990a0a. Prepare executable PostgreSQL 16 synthetic transaction and race fixtures without changing any application table, function, ACL or review-only gate. Keep the Phase 3 85-table rollback-only catalog rehearsal separate. No production migration or database connection. Since actual catalog and independent evidence are unverified, implement only admission, dispatch, uncertain and begin-fence in a deliberately separate fixture schema. No confirm-fenced, closure, spend, terminal, provider operation or issuer. This is not production authority code.

## Specific cause / solution
Phase 4 tested deterministic compare-and-append, not simultaneous database sessions. The fixture models a global budget lock then an existing registry row lock, even when scope is absent; it compares sequence and epoch after locking, inserts scope/operation/fence/event atomically, and increments a synthetic meter in the same transaction. Exact composite FKs and unique physical digest / operation ID constraints reject inconsistent rows. The runner creates a fresh Unix-socket-only cluster as an unprivileged account, with no connection arguments, no inherited connection environment, time-bounded psql calls, and a cleanup trap. It observes the second session blocked by the first via pg_blocking_pids before releasing the first transaction; it does not rely on an arbitrary sleep as proof of overlap.

## Before and after
| Concern | Prior pure review | New synthetic fixture |
|---|---|---|
| Concurrent append | Sequential simulation | Two real sessions prepared to require observed blocking |
| Missing scope | Pure claim comparison | Registry lock + transactional scope insert |
| Operation collision | Per-journal model | Unique synthetic operation PK across objects |
| Atomic rollback | Immutable plan | SQL transaction with scope, operation, event and meter |
| Fence vs dispatch | Model transition denial | Epoch recheck after shared lock |
| Capacity | No port | Synthetic unit counts only; not application byte quota |

## Architecture
```mermaid
flowchart LR
 A[Fixture session A] --> L[Shared budget row lock]
 B[Fixture session B] --> L
 L --> R[Existing synthetic registry lock]
 R --> H[Sequence and epoch check]
 H --> J[Atomic scope / operation / fence / event inserts]
 J --> M[Synthetic meter]
 M --> C[Commit or rollback]
```

## General and specific logic
- Use named fresh database tw_fencing_fixture, fixture identity, PostgreSQL 16 and Unix socket. Reject any tw_identity schema or preexisting fixture schema. Runner starts its own temporary cluster; do not point at a hosted server. Run only in isolated environment, as documented in phase 1, with reviewed PostgreSQL tools. No test installs dependencies. No deployment/CI registration.
- Source-only fixture uses four core relational records and synthetic registry/budget/meter. Existing actual phase 3 relations remain entirely closed. Meter counts inserted records in units, not logical bytes, and is only a rollback invariant. Fixture SQL compares head sequence and epoch, not the Phase 4 complete journal digest. It does not implement real actor/session, role, provider credential, evidence, alias resolution or cross-ledger authorization. A unique digest tests only collision behavior, not actual physical identity.
- First transaction race: two admissions at head zero for same object. Confirm first holds transaction and second blocks, commit first, require second fails with SQLSTATE 40001. Assert exactly one event and no losing operation. Second race: admitted writer versus fence; fence wins, stale dispatch rejected after lock, fresh-epoch dispatch rejected while closing. Third race: dispatch wins, stale fence request rejected; a new explicit fence at the fresh head closes admission, then uncertainty is recorded at epoch 2. No cleanup confirmation.
- Additional cases: global duplicate operation on a different object (after attempted scope insertion), duplicate physical key across tenants, wrong organization, explicit rollback of scope/operation/event and meter, dispatch uncertainty and duplicate dispatch rejection, unsupported confirmation rejection. Final synthetic meter counts assert expected exact totals. No actual provider effects or real storage release. Real catalog, quota functions, auth, locks with other application paths and restart durability remain unverified.
- Proposed next: run both separate rehearsals in supported isolated PostgreSQL 16, reconcile real catalog and quota, design independently authenticated closure and coverage references, and then integrate reviewed transactional admission interfaces across each writer/token path. Do not add operational signer until real provider-side drainage and exclusivity are demonstrable.

## Verification limits and user-facing design
Prepared fixture and runner, with no PostgreSQL execution in this environment. Actual syntax/SQL compilation, real lock observation, race outcomes and cleanup remain pending until runtime review. No change to user interface, user manual, live flags, production data or provider credentials. Release NO-GO.

## Actual verification and reverse race preparation
Three concurrency cases are now prepared, including the dispatch-wins ordering. The fixture tests never automatically retry the rejected request: the scripted next fence is an explicit synthetic new command at the expected head. Verified five source assertions on the committed fixture and final proposed runner: fresh cluster guard, lock order, atomic insert/meter shape, observed-blocking requirement for all three prepared races, and no application namespace writes or activation. Locally copied the final runner and existing prerequisite script; Git blob hashes 15c948976d05e4f575bd2eda2199952a98bba7fd and db027381aecf769e3a1032d0b6ae338984d3a3fc. `bash -n` succeeded. Invalid connection arguments returned 64. Normal invocation returned 2 before creating a cluster because initdb, pg_ctl and psql are absent and the current account is root. No SQL or database race was executed. No claim of database correctness or cleanup success. The test cluster uses fsync off for isolated transaction checks, not crash-durability testing. All 11 backend capability flags remain false.
