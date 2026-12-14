# D3 phase 38B — disposable independent trust-pin persistence

## Goals and decisions
Continue Phase 38A in its isolated branch. Reuse the Phase 37 signed mixed-lane fixture and actual publication lookup. Rehearse an independent pin database in the existing disposable PostgreSQL 16 cluster, using a separate database, schema, history and CAS transaction. No production migration, service credential, operational adapter or gate change. The shared cluster and fixture superuser are NOT a separate administrative trust boundary.

## Before / after and specific cause
The candidate review returned immutable references but did not persist them. A later caller could use a stale pin or lose advancement state on restart. Prepare a single-row locked CAS with append-only revision/digest/proposal history, predecessor FK, monotonic head trigger, deferred orphan rejection and immutable anchor. Persist genesis from the synthetic key vector rather than publication DB. Only the reviewed exact committed attempt is passed to the test-only CAS; no direct publication dependency in the pin database.

## Architecture
```mermaid
flowchart LR
 G[Independent synthetic genesis] --> P[(Separate pin DB)]
 S[(Disposable publication DB)] --> R[Exact record and attempt lookup]
 P --> V[Phase 38A signed review]
 R --> V
 V --> C[Expected and next pin references]
 C --> P
```

## Step-by-step logic
1. Enable existing secret-free CI for the isolated branch. Preserve both Node matrices and six PostgreSQL suites.
2. Add guarded SQL for the separate database; initialize anchor, revision zero and head atomically.
3. Extend test-only CLI to consume pin read from independent database; ignore candidate-file trust, compare actual canonical bytes and exact evidence using Phase 38A.
4. Exercise revision 1 and 2, skipped genesis, unresolved competing publication, rollback/fault injection, two concurrent CAS calls, direct mutation and orphan rejection, controlled cluster restart and replay rejection.
5. Run CI and record results separately. No supported local Node/PostgreSQL execution available.

## UI/manual
No customer-facing behavior, new design, filename display, runtime registration or manual change. Keep existing UI and all guards inactive. Release NO-GO.

## Limitations
SQL validates CAS/reference consistency, not signatures or authentic publication evidence. A privileged caller can fabricate reference inputs or bypass fixture protections. Same cluster, owner and host are deliberate test simplifications. No independent key custody, trusted clock acquisition, production trust store, authenticated readback, crash/power-loss or restore/rollback resistance. Separate administrative boundary, materialized snapshot provenance and retained publication inventory remain necessary. No production readiness claim.
