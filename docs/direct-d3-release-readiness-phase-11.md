# D3 release readiness — phase 11: atomic dual-journal transaction rehearsal

## Goals and decisions
Continue from d03dc6cbb3b60aa0d6e84c7e77d0cc2c65892ff4. Prepare a separate synthetic PostgreSQL 16 fixture and fresh-cluster runner for paired namespace/object events, exact shared commit identity, lock coordination, barrier ordering, and rollback. Do not edit the Phase 3/9 closed catalog rehearsals, the existing Phase 5 fixture, any live schema, route, provider transport or gate. A synthetic commit record is a logical chronology marker, not a proof of authorization or actual provider effect.

## Cause / before and after
Phase 10 reviewed paired events in memory, but independently valid journal sequences cannot establish shared commit or barrier chronology. The fixture gives each paired append one global commit ID with namespace sequence, object sequence, member revision and exact operation identity. Both event projections reference that row. Deferred reverse foreign keys require both projections at commit, except an explicitly namespace-only barrier. A missing event causes a transaction failure, rolling back the operation, shared record, other event and synthetic meter update together.

| Concern | Prior review | New synthetic rehearsal |
|---|---|---|
| Paired events | Immutable proposal | Shared logical commit identity and exact projections |
| Partial insert | Model rejection | Deferred FK failure at COMMIT |
| Concurrent heads | Combined digest | Locked synthetic sequences and epochs |
| Membership | Supplied list | Fixed fixture namespace revision and exact object/tenant/physical membership |
| Barrier ordering | State consistency | Namespace sequence orders admission/dispatch/barrier |
| Accounting | Pending policy | Synthetic namespace units; not real tenant quota |

## Architecture
```mermaid
flowchart LR
 A[Session A] --> L[Budget lock]
 B[Session B] --> L
 L --> N[Namespace lock + membership revision]
 N --> O[Existing object row lock]
 O --> H[Compare both synthetic heads]
 H --> C[Shared logical commit record]
 C --> E[Namespace event]
 C --> P[Object event if paired]
 E --> D[Deferred FK checks at commit]
 P --> D
 D --> R[Atomic commit or rollback]
```

## General and specific logic
- The independent runner starts its own private Unix-socket-only cluster, accepts no connection arguments, inherits no PG credentials, checks PostgreSQL 16 tools/non-root, sets timeouts and cleans up. The fixture requires a named synthetic database, fixture role, no application namespace and no existing fixture schema. Reuses the reviewed Phase 5 runner structure; no CI or migration registration. The cluster uses fsync off for transaction checks, not crash durability.
- Fixture supports admit, dispatch, uncertain and namespace-only begin-barrier only. A shared globally unique commit ID pins exact namespace, membership revision, object and operation tuple; namespace sequence orders paired and barrier records. Event projections reference exact commit ID and sequence, and reverse DEFERRABLE INITIALLY DEFERRED FKs require the namespace event and conditional object event by transaction end. Namespace-only barriers have no object projection. Immutable history triggers and revoked PUBLIC access; no operational authority. A test-only fault argument omits either projection to exercise failure at COMMIT. Never expose this function as a service.
- Lock global synthetic budget, existing namespace, existing object row; compare current revision, exact organization/physical identity, namespace sequence/epoch and object sequence. No object fence is implemented here; object epoch remains 1 while late uncertainty can be recorded at namespace epoch 2. A real adapter must validate both complete digests, all member/object histories, credential ancestry, actual actor/session, provider evidence and object fence state. This fixed synthetic membership is not a real resolver or namespace creation protocol.
- Three concurrent cases: same namespace head across two different tenant objects, barrier wins versus dispatch, and dispatch wins versus barrier. Require actual second-session blocking by first via pg_blocking_pids before committing the first; stale second must fail SQLSTATE 40001. Test fresh dispatch after barrier denied, explicit subsequent barrier at new head, late uncertainty preserved. No auto retry. Additional negative cases: missing namespace/object projection (23503), duplicate global operation/commit ID, wrong tenant/namespace/physical identity, stale object head and membership revision, explicit rollback, unsupported confirmation. Exact final record and meter counts required. No real closure, evidence, rotation, session, quota or provider behavior implemented.
- Synthetic meter counts planned rows per namespace in the same transaction. It is not byte quota, tenant allocation, real retention or completion reserve. No raw credentials, provider operations, signing or cleanup. Actual lock graph with all application paths, absent namespace race, shared credential rotation, part-token closure, restart durability and ambiguous commit recovery remain unresolved.

## Next steps
1. Execute this and prior isolated PostgreSQL rehearsals on supported PostgreSQL 16, verify constraints, true race outcomes, cleanup and rollback. Run the pending Phase 10 runtime tests and project typecheck under supported Node.
2. Reconcile authoritative namespace membership/overlap and session/credential ancestry, shared infrastructure accounting, global ID allocation, complete histories and evidence provenance. Design a real atomic transaction interface with durable logical commit identity and membership revision.
3. Prepare further isolated races for namespace creation, key rotation and late token issuance, paired closure and cross-journal integrity across restart. Validate the exact cleanup-spend lane separately, with no generic post-barrier writer exception.
4. Only then review shared admission integration across all writers and credential issuance routes; no provider calls on missing or ambiguous commit, no signer until independent proof and full operational review.

## UI / manual / release
No UI or user manual change. No live migration, provider call, credential change, production data or deployment. Release NO-GO. PostgreSQL execution is pending.

## Source review correction
The runner uses braced positional parameter 10 for commit identity. Each deliberately missing projection test additionally requires the returned synthetic commit ID to appear and the expected named deferred constraint to fail, rather than accepting any 23503 failure. Six source assertions passed on the re-fetched SQL and final runner text (guard, exact pairing, lock order, race observation, deferred rollback checks, no application writes). PostgreSQL binaries absent; local UID 0 and Node 22.16.0. No SQL execution or actual race result. All eleven capability flags remain false.

The deferred-failure test sends BEGIN, append and COMMIT on separate input lines to ensure the append result is observable before the deferred check. This remains a prepared test, not a passed runtime result.

## Executed local verification
Re-fetched the final source at 1369b539ac54ab8cfb01d6651386e9713820501e. Runner Git blob 65e07dfb8c2de16be2a49eb3c1f4a511503a8d47 and prerequisite blob db027381aecf769e3a1032d0b6ae338984d3a3fc match exact local copies. Bash syntax validation passed, invalid argument invocation returned 64, both isolated SQL string constructor checks passed (including positional parameter 10, fault/revision and barrier IDs), and normal invocation returned 2 before cluster creation due to missing initdb/pg_ctl/psql and root account. Repeated all six source assertions against the final committed runner and SQL (SQL blob e75b54ca7b143a461be25f80f8c18899bf3e72db); all passed. No database was started, no SQL compiled/executed, no actual concurrency, deferred FK or rollback test ran. Prior Node regression suites were not rerun. All 11 backend gates remain false.
