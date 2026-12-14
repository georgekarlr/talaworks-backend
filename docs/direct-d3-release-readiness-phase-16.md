# D3 release readiness — phase 16: persistent single-use dispatch handoff rehearsal

## Goals and decisions
Continue from verified Phase 15 commit 3e68140afb456aa3ffb5d5c528e803308221003c. Add a synthetic transaction extension to unused Phase 11 and 14 fixtures, not a migration, transport, receipt issuer, operational grant or retry mechanism. Keep all previous source and capability gates unchanged. Use one immutable handoff per committed dispatch attempt and operation, one owner incarnation and transport digest, one mutually exclusive boundary record, and append-only observation references. Use the existing conservative shared budget lock for serialization. A controlled PostgreSQL restart with fsync and synchronous_commit enabled is prepared; it is not a crash test or evidence of provider exactly-once delivery.

## Specific cause and before / after
Phase 15 models one supplied replay but cannot exclude a second independent history or establish persistent ownership. A committed dispatch may have been followed by a send, even if no acknowledgement was recorded. A missing marker, timeout or database reconnect cannot safely grant a new owner or retry. The fixture makes competing historical claims and boundary decisions mutually exclusive and preserves unresolved and conflicting references.

| Concern | Before | Synthetic rehearsal |
|---|---|---|
| Ownership | One supplied history | Global unique attempt, operation and handoff IDs |
| Exact commit | Reference binding | Dispatch-only composite FK and committed terminal FK |
| Boundary | Pure replay | Single possible-send or pre-send exclusion row |
| Barrier | Independent state | Shared lock serializes marker with barrier |
| Outcome | Structural history | Persistent observations and sticky conflict |
| Recovery | Unspecified durable state | Read-only lookup and controlled restart scenarios |

## Architecture
```mermaid
flowchart LR
 D[Phase 14 committed dispatch] --> L[Shared budget and namespace lock]
 L --> H[Immutable unique handoff]
 H --> B[One boundary decision]
 B --> M[Possible-send marker]
 B --> X[Pre-send exclusion references]
 M --> O[Append-only observations]
 O --> Q[Read-only lookup]
 X --> Q
 Q --> E[Execution disabled]
```

## General and specific logic
- Fresh private PostgreSQL 16 Unix-socket-only cluster, named synthetic database and role, no connection arguments or inherited PG credentials. Load exact Phase 11 and 14 fixtures unchanged; require all base journals, operations, attempts, terminals and meters unused. Three additional relations with revoked PUBLIC access and immutable update/delete/truncate guards. No application schema or activation.
- Handoff PK globally unique, one attempt and operation each. Exact composite FKs bind commit kind dispatch, operation and namespace; proposal digest and committed terminal evidence references match. Synthetic claim function locks global budget then namespace, rejects duplicate IDs, barrier and existing uncertainty. It cannot prove fresh initial receipt, real live owner, actor/session or transport canonicalization. Supplied digests are not authentication. No actual recovered-commit claim path may use this fixture; controlled synthetic claim is not a safe operational implementation.
- Boundary PK enforces one possible-send marker or pre-send exclusion, both tied to exact handoff/owner/transport. Marker requires pre-barrier namespace and no recorded uncertainty; exclusion requires two synthetic positive references and no marker. No deletion, lease takeover, transfer, reopen or second marker. A marker before barrier remains outstanding even if barrier commits next; a barrier is not confirmation of drainage. The lock serializes synthetic ledger operations only, not external network transmission, root rotation or owner revocation.
- Observations capped at 128, contiguous next sequence checked under lock, require possible-send boundary. A missing result is two null fields. Read-only lookup binds exact handoff, owner and transport; unknown absence, claimed-unknown, send-unknown, excluded-reference, outcome-reference and conflict-held. Late response cannot resolve prior unknown; a separate reconciliation may structurally resolve; contradictory nonnull record/digest tuples produce sticky conflict. Evidence/source independence, real provider result, token closure and drainage remain unverified.
- Prepared five observed-blocking races: competing claims, exclusion versus marker, marker versus exclusion, barrier versus marker and marker versus barrier (both may commit in that order, marker remains unknown). Includes wrong owner, admission-only commit, explicit claim rollback, duplicate claim/marker, late response/reconciliation, sticky conflict, stale observations, post-barrier claim, and controlled restart. All test data are synthetic; no provider request. fsync and synchronous_commit explicitly enabled for the restart exercise; no power-loss or abrupt process/crash simulation. Synthetic meter counts proposed rows only; expected A 57 and B 16, not tenant bytes or actual infrastructure accounting.
- Future operational requirements: durable attempt and handoff identity, authenticated fresh owner and initial receipt, authoritative membership, real request binding, complete credential lineage, paired closure and exact cleanup-spend lane. Actual lock order across all writers, provider exclusivity and independent evidence need separate verification. Never send based on recovered records alone. No automatic retries or live transport integration.

## Step-by-step next implementation
1. Execute all pending isolated PostgreSQL rehearsals and supported Node project tests; check actual constraints, stale-head and race outcomes, restart retention, and accounting. Fix any runtime defects before further persistence integration.
2. Reconcile full lineage and all writer surfaces against the durable admission/handoff contracts, including namespace-only issuance and multipart ownership. Define a real authoritative adapter, independent receipt evidence, positive send exclusion and one-shot network boundary; do not mount it.
3. Prepare unified atomic closure and barrier/rotation scenarios, including old owner and uncertain send, before real quiescence attestation. Resolve namespace overlap, accounting, lock graph and retention.
4. Review provider/runtime guarantees and live activation only after end-to-end verification, independently authenticated evidence, and explicit release approval.

## UI / manual / release
No UI, manual, live database, credentials, provider requests or deployment changes. All capability guards remain disabled. Release NO-GO. SQL and concurrency/restart execution pending.

## Executed source verification and final runner refinement
Re-fetched initial implementation at 6d99bac5a88dfdf64823744ae7d2f173aa9cc917 (SQL blob 753e7e8417cfa8ce72b1530a74ae7a2a6fe25022). Eight source-structure assertions passed on SQL and final runner: isolation, committed dispatch binding, unique ownership/boundary, barrier checks, sticky outcome observation, five observed-blocking races, restart retention, no application writes/grants. The final runner explicitly retains a claim without marker through controlled restart, rejects duplicate ownership and fresh marker after barrier, then records exclusion references; also tests wrong transport digest. Expected meter arithmetic: each synthetic admission costs 6 units and dispatch 5 (submission, terminal, shared record, two projections, plus operation on admission); A 4×11 + 2 barrier + 6 handoff/boundary + 5 observations = 57, B 11 + 2 + 2 + 1 = 16. These are expected counts, not execution results. Local inspection confirmed UID 0, Node v22.16.0 and no initdb, pg_ctl or psql on PATH. No shell execution, SQL compilation, database restart, real race test, provider or full suite executed in this turn. Phase 15 report records 16 isolated tests and strict standalone typecheck from the prior implementation turn; those were not rerun. All 11 backend capability guards remain false.
