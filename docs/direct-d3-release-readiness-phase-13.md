# D3 release readiness — phase 13: admission transaction outcome review

## Goals and decisions
Continue from da476ceb7fbc57d1a65ccb98aaf9f09ff5414863. Define an inactive, composable contract for binding one proposed dual-journal append attempt and interpreting response/reconciliation record references. Do not implement an operational durable adapter, transaction RPC, provider dispatch, receipt issuer, retry loop, credentials, schema installation or activation. Keep Phase 10 joined planner and all earlier rehearsals unchanged. The new module does not call the planner yet; the input must eventually be derived from its locked, authenticated results.

## Specific cause and before / after
Phase 10 plans paired events and Phase 11/12 prepare atomic transaction fixtures, but a missing response cannot establish whether a real transaction committed. Treating timeouts, missing lookup rows or rejected transport responses as definitive rollback could permit duplicate or unauthorized provider dispatch. An exact immutable proposal and a separate durable submission/commit/rejection protocol are needed. A matching digest is only structural binding, not proof of provenance.

| Concern | Before | Review contract |
|---|---|---|
| Attempt identity | Joined proposal | Independent attempt ID and exact operation binding |
| Expected result | Proposed next digest | Both heads, sequences, epochs and membership revision pinned |
| No response | Unresolved | Explicit unknown after submission |
| Missing lookup | Unresolved | Never treated as final rejection |
| Late response | Unresolved | Cannot resolve prior ambiguity; conflicting refs held |
| Positive record | Unverified | Exact commit or terminal rejection reference only |
| Duplicate submit | Unresolved | Repeated submission in one history rejected |

## Architecture
```mermaid
flowchart LR
 J[Future locked joined planner] --> P[Immutable proposal reference]
 P --> S[Future durable submission marker]
 S --> U[Unknown until outcome]
 U --> R[Exact response reference]
 U --> L[Independent reconciliation lookup]
 R --> V[Structural outcome review]
 L --> V
 V --> H[Execution disabled]
```

## General and specific logic
- Bind 16 fields: attempt and operation UUID, namespace digest, object UUID, canonical identity digest, membership revision, actor/session, transition, exact request digest, expected/next joined digests and both next sequence/epoch tuples. SHA-256 domain-separated ordered primitive tuple; property order irrelevant. Admit/dispatch require epoch 1 in both journals, uncertainty can be recorded in epoch 2. Bound each sequence to existing review cap 4096. Exact own enumerable data fields only; reject extras, accessors, symbol/nonenumerable fields, malformed IDs/digests and unsupported transitions. Copies immutable primitive inputs. Do not accept raw credentials. Actual plan derivation, global uniqueness, actor/session and membership provenance still external.
- Replay at most 128 observations for one immutable attempt; exactly one submitted marker before responses/reconciliation. No submission means not-submitted; submission with no definitive reference means unknown. A null, malformed, wrong-attempt/digest, timeout, missing row or generic rejected response remains unknown. Exact response envelope binds attempt ID, proposal digest, record ID, outcome kind and evidence digest. The committed-reference kind requires a real committed transaction record in future; rejected-reference requires a durable terminal tombstone excluding any later commit of that exact attempt. No such real records are created here. Outer malformed history throws; a future adapter must treat that as held, never permission.
- Once a missing/invalid initial response is recorded, subsequent response observations alone cannot resolve ambiguity. A dedicated reconciliation observation may structurally resolve it; once reconciliation begins, initial response cannot resolve. Even a late exact record is retained for conflict detection: different positive record kind, ID or evidence digest for same proposal makes unknown sticky across the remainder of supplied history. Exact repeats harmless. The first response is only considered on the premise that the future durable history includes all timeout/abort observations; incomplete history is not detectable by this module. Bounds are review limits, not retention policy.
- Every return says execution disabled; no permit, provider function, dispatch callback, retry decision, authority signature, endpoint or persistence. Reference-only committed is not a dispatch grant. A durable transaction that recorded dispatch could have been followed by an already-sent provider request; after ambiguous outcome never replay provider transport on recovered record alone. Committed admission is not committed dispatch. No final record is authenticated, even if its exact digest matches. The module cannot establish independent source identity or verify genuine commit/tombstone contents.
- Future persistence design: atomically allocate globally unique attempt identity, durable submission/outcome history and immutable terminal records under namespace/object locks and current actor/session. Exact rejection tombstone and commit must be mutually exclusive, with no later commit after tombstone. Reconciliation must read authenticated authoritative durable state, not stale replica or cached absence. Bind actual Phase 10 expected/next digests and Phase 11 commit identity and both projections; separate transaction commit from provider side effect. Require live authorization, complete ancestry, stable writer lane and one-shot transport ownership, including a durable uncertain-send recovery strategy. No automatic resubmit, no raw HTTP fallback, no cleanup exception. This phase does not claim to solve the network/commit gap or crash recovery.

## Implementation sequence
1. Add pure proposal and outcome contracts; test exact binding, malformed input, ambiguous/missing replies, late observations, contradictory receipts and duplicate submission. Preserve existing schemas/routes.
2. Design a private durable attempt/outcome record with global ID, atomic terminal exclusivity, verified commit/projection joins and authenticated authoritative read interface. Address missing/ambiguous commit, restart and conflicting observation records; never infer rejection from absence. Prepare synthetic transactional tests for commit versus rejection tombstone, concurrent submissions, stale heads, replay and restart.
3. Execute all pending isolated PostgreSQL 16 and supported Node checks, including Phase 10, and real source/lock/accounting review. Reconcile namespace equivalence, key/part-token lineage and independent evidence. Integrate the pure contracts with the actual locked planner only after validation.
4. Design separately reviewed live single-use dispatch handoff and provider outcome reconciliation. No live writer mounting, provider requests, signer or capability changes until durability, trust, exclusive custody and operational review are proven.

## Executed verification
Node 22.16.0 isolated tests: eight passed, zero failed after correcting a test syntax error and strengthening late-response conflict handling. Strict standalone TypeScript 5.8.3 no-emit check passed for module and tests. Local Git blobs 15513bb94c1efb00308809a7df103d11ad07e757 and cdd44da5debbe26acc069ad9143913199816b2d3. Source blobs checked against the proposed commit before branch update. Previous 37 recorded isolated tests and pending Phase 10 suite not rerun. Node is below project minimum 22.18.0. PostgreSQL tooling absent, root local UID; no SQL or database execution, full build, actual adapter, reconciliation source or provider access. All eleven capability guards remain false.

## UI / manual / release
No UI or user manual changes, no filename surfaced in application. No real credential, provider, database, migration or deployment change. Release NO-GO.
