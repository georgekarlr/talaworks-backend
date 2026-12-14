# D3 release readiness — phase 10: joined namespace and object journal review

## Goals and decisions
Continue from aa6f19d34381cfd21c01a4e76599638fdd055604. Reconcile the Phase 8 namespace model, Phase 2 object model, Phase 4 identity/head contracts, Phase 6 closure references and Phase 7 adapter inventory. Add an inert joined review and paired append planner, not an operational transaction, transport, authority, issuer or cleanup grant. Phase 9 remains a rollback-only schema rehearsal.

## Cause / before and after
The two ledgers can each accept structurally valid history while disagreeing on operation identity, lifecycle or completeness. Namespace-only account and bucket token issuance must not create fictitious object operations; part-token and ordinary writer operations must match exactly. A final-state comparison alone can hide a missing uncertainty transition.

| Concern | Before | Joined review |
|---|---|---|
| Scope inventory | Individually supplied journals | Exact supplied member identity digests, no duplicate object or physical key |
| Linked operation | Separate local IDs | One-to-one ID, object, physical digest, request digest, role and class |
| History | Independent replay | Exact ordered per-operation lifecycle comparison |
| Closure | Independent references | Recomputed object closure digest and exact common namespace proof fields |
| Barrier | Independent states | Closing object requires namespace barrier; confirmation and terminal excluded |
| Append | One-object plan | Both heads bound into a single proposed pair |

## Architecture
```mermaid
flowchart LR
 M[Externally established namespace membership] --> J[Joined review]
 N[Complete namespace history] --> J
 O[Complete object histories] --> J
 C[Closure reference records] --> J
 J --> H[Combined review digest]
 H --> P[Paired admission / dispatch / uncertainty plan]
 P -. future locked transaction .-> D[Durable dual journals]
```

## General and specific logic
- Require the supplied member list and object journals to agree one-to-one on exact canonical identity digest, including empty member journals. Deny duplicate object/physical digest, missing or extraneous journal, and orphan linked namespace operation. Limit to 128 member journals and 16384 total object events, with existing per-journal 4096 limits. This is a bounded review design, not retention policy. The supplied list must eventually come from an authoritative locked registry; this code cannot detect a member omitted from both lists, wider credential reach, actual namespace aliasing or truncated history that appears internally valid.
- Replay both models. Part-token and writer records must map to one exact object operation with equal request and physical digest, operation class and compatible surface/credential role. Account and bucket token records remain namespace-only. Translate namespace close to object conclude and compare each linked operation's entire ordered lifecycle. Part-token issued is namespace-only observational detail; object permit remains dispatched/uncertain until matching closure. Independent sequence counters do not prove cross-ledger chronology; future transaction commit identity and verified session mapping are required.
- Closure records must match exact object journal sequence, role, operation class, request and recomputed reference; match the common outcome/drain or revocation/exclusion references to the namespace event. Part-token inventory/unusability must also match; separate descendant drainage reference is not inferred. Extra or duplicate closures denied. The records remain unverified references. No actual closure authority or evidence authentication.
- An object closing journal requires a namespace barrier; fenced/terminal histories are denied, since independent provider evidence is not established. This does not establish that the barrier preceded every object event in real time. No exact cleanup lane, spend or terminal settlement. Namespace barrier scope and service impact remain unapproved.
- Pair planner accepts only ordinary admit, dispatch or uncertain, with identical operation ID and event kind. Compare expected joined digest, derive namespace epoch/sequence and object event through the existing planner, replay the combined proposed histories, return immutable review-only events and next digest. No DB, raw HTTP, credential, signature or permission. Closure writes, namespace-only events and fence initiation require separate reviewed transaction protocols. Both heads must be reloaded under locks in a future transaction; do not use the digest as authentication or a durable commit receipt.
- Shared storage budget lock, canonical overlapping namespace locks, actual domain/registry locks, scope/session/key/operation rows, and both complete histories must be reconciled before atomic append; no provider call inside transaction. Cross-journal commit identity, global operation uniqueness, actual request digest semantics, authoritative multipart session and membership resolution, real quota policy, independent provenance and ambiguous commit recovery remain blockers.

## Implementation sequence
1. Reconcile existing contracts and exact linked operation requirements, preserving all prior code and closed schemas.
2. Prepare joined review and paired append contract; add regression tests for namespace-only issuance, membership substitution, linked identity/class, stale heads, one-sided transitions, barriers, closure references and unsupported confirmation.
3. Execute isolated supported runtime tests and Phase 3/5/9 PostgreSQL rehearsals. Design atomic transaction record linking both event sequences and authoritative membership revision, with real global ID constraints and shared accounting.
4. Prepare synthetic parallel fixtures for namespace barrier versus object admission/dispatch, rotation, late issuance, exact part-token closure, missing member and cross-journal rollback. No automatic retry or provider operation on uncertain commit.
5. Review operational namespace impact, all writer paths, exclusive custody and evidence provenance before any issuer or provider integration.

## UI / manual / release
No UI or manual changes, no new filenames in application. Existing transport and capability guards unchanged. Release NO-GO.

## Verification and limits
Eleven new Node regression cases prepared (eight initial cases plus part-token issuance/closure, final-state uncertainty mismatch and never-dispatched reference reconciliation). Executed six equivalent source-structure assertions on the committed module at dd9c0769ef07c5a8aea4245e3d5248fccfa31ee3 (blob 2a73c60652448a7a45c5d1522ac06f8b36455e18): membership, one-to-one linkage, full lifecycle comparison, common closure-reference matching, paired expected-head proposal, and disabled execution boundary. All six passed; these are static source checks only. The new Node suite and supported project typecheck were not executed in this environment. Local tool inspection confirms Node 22.16.0 and TypeScript 5.8.3, with psql unavailable. No SQL or provider calls were performed. All eleven capability guards remain false. The prior 37 isolated test cases were recorded in earlier phases and were not rerun here. No actual atomic commit, authoritative membership, session proof, evidence provenance or provider drainage is established.
