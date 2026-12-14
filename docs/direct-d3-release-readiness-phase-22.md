# D3 release readiness — phase 22: pinned checkpoint lifecycle and global identity foundation

## Goals and decisions
Continue from 0b333a527f10b4cc086f3f474884f3cd92a5a092. Prepare two pure, inactive review modules: a globally scoped allocation reference ledger and an offline Ed25519 checkpoint verifier. Use a pinned public verification key, separately supplied expected latest revision and digest, a caller-supplied trusted clock, full genesis-to-head history and fixed membership. No issuer, production key, network I/O, durable high-water mark, application authority or live provider integration. Test keys generated in memory only. An authentic signature on a supplied reference is not evidence that the snapshot is complete or current.

## Specific cause / before and after
Phase 21 cross-lane review detects collisions within one supplied namespace and compares its inventory to a supplied digest. A coherent history and replacement checkpoint could still pass, and identities across namespaces and credential/operation domains were not reserved in a common registry.

| Concern | Before | Prepared solution |
|---|---|---|
| Identity | Per-namespace reference sets | One immutable UUID allocation ledger across supplied namespaces/domains |
| Physical alias | Separate supplied bindings | Duplicate canonical object digest rejected |
| Ownership | Separate lane checks | Preceding exact namespace/domain owner required |
| Checkpoint | Unauthenticated digest | Canonical signed record chain with pinned key |
| Stale history | Matching supplied hash | Exact independent latest revision/digest and freshness checks |
| Registry rollback | Not pinned by inventory | Registry prefix count and head in each signed record |
| Namespace omission | Per-namespace review | All namespace allocations included in each manifest |
| Membership | Fixed supplied revision | Fixed revision and membership digest across checkpoints |

## Architecture
```mermaid
flowchart LR
 G[Immutable supplied identity allocations] --> R[Registry prefix digest chain]
 P[Separate trusted issuer key and expected head] --> V[Offline signature and revision verifier]
 H[Signed checkpoint history] --> V
 R --> V
 M[Separate supplied current namespace manifests] --> V
 T[Trusted clock input] --> V
 V --> D[Signed references only / execution disabled]
```

## General and specific logic
- Registry: bounded decoded-data copy; up to 4096 allocations. Exact ordinal, UUID, kind, namespace digest, nullable owner UUID, binding digest. A single UUID globally within this supplied registry, no reuse or replacement; namespace introduced first with matching digest. One object per canonical physical digest across namespaces; actual physical resolver external. Scope same namespace and earlier owner in allowed domain: account root, bucket/part account, writer account/bucket/part, fence object, attempt-commit account/bucket/part/writer, receipt/handoff attempt, provider outcome handoff. One handoff allocation per attempt. Same logical writer/node and same synthetic attempt/commit/own receipt identity represented by one allocation rather than separate aliases. Independent journal commits have separate kind. Uncommitted proposals may require prior operation allocation; no actual admission is implied. Registry hash chain is domain-separated, stream-bound, with exact prefix heads and namespace introduction ordinal. No true allocation transaction, actor authorization, globally complete inventory or validation of actual binding digest provenance.
- Checkpoint: exact stream/issuer UUIDs, pinned canonical Ed25519 DER SPKI hex (44 bytes), canonical domain-separated signing message, 64-byte signature, SHA-256 record digest includes signature. Genesis binds stream, issuer and key. Verify every signature offline, contiguous revisions from 1, exact previous digest, nondecreasing issue time not in future, positive validity window at most 30 seconds. Historical expiry allowed; latest must be unexpired against trusted clock. Exact independently supplied expected revision and record digest required, not just signer validity. Bounds 128 checkpoint revisions, 128 namespace manifests, 512 commits and 256 attempts per lane in each manifest. Bounds are review limits, not retention/production policy. No signer key rotation or compaction/rebase.
- Each record binds exact global identity registry prefix count and head; count cannot shrink and latest must consume entire supplied registry. Manifest includes every namespace introduced by that prefix, canonical sorted by digest; duplicates and omissions denied. Per namespace: membership revision/digest fixed, commit/attempt counts cannot decrease, unchanged commit count must preserve both chronology and joined digest, increased commit count must change chronology head, increased attempt counts require new inventory digest. Observation-only inventory change allowed. Latest manifests must match separately supplied current manifests exactly. Actual derivation of manifests from Phase 21, registry claim coverage against every lane/credential/object event, authentic membership/physical alias resolution and complete inventory-prefix preservation at advancing counts are not implemented. Signed digest equality cannot prove actual database truth. A stale/replaced trust pin, compromised key, or trusted signer rewriting advancing histories is not defeated by this verifier alone. All outputs execution disabled; no permission.
- The verifier only checks signed references relative to supplied trust and data. A production design requires independently maintained authenticated non-rollback current head, secure clock and signer isolation, full historical projection and receipt coverage, verified namespace overlap, per-snapshot generation binding, no dropped operations, revocation and key rotation policies, complete lock graph and durable crash recovery. No application imports or route changes.

## Proposed atomic rotation / persistence contract (design only)
Use a dedicated immutable allocation registry and durable checkpoint stream in a future isolated fixture. Before writes, lock the budget singleton and registry/namespace rows in stable deterministic order; reserve exact new root allocation, verify old root and both journal/checkpoint heads and existing barrier, then append retirement and replacement registration as one transaction with one shared rotation identity. Both events and allocation must commit or none; preserve old descendants and outstanding sends. Barrier/rotation and dispatch must serialize at the same authoritative boundary. A lost commit acknowledgement remains unknown; reconcile exact durable rotation identity read-only, never infer absence from a timeout. Test competing rotations, old-root dispatch, barrier order, duplicate allocation, rollback of second event and controlled restart. Actual multi-event commit representation, DDL, SQL/locking execution, global ID reservation, independent signer and high-water mark storage remain future work. A checkpoint issuer must read a single committed coherent snapshot, verify complete coverage and durable history; publish only via compare-and-swap of authenticated current revision. No provider request in DB transaction. No live migration or issuer implementation here.

## Implementation sequence
1. Verify new pure modules and isolated regressions; compare committed source hashes. Rerun complete joined suites on supported Node, resolve actual integration defects and execute pending PostgreSQL 16 fixtures.
2. Reconcile registry allocations against every event/attempt/receipt/handoff and physical identity from Phase 21, including unresolved allocation and historical records, and derive exact manifest and predecessor proofs. Add authoritative snapshot and checkpoint lifecycle transaction fixture; test atomic root rotation, monotonic head CAS, competing allocation, rollback, crash and ambiguous result. No installation.
3. Verify provider exclusivity, all writer paths, exact cleanup lane, independent evidence and authenticated high-water mark before considering issuer implementation.
4. Require end-to-end tests, independent review and explicit release approval. No production activation.

## Executed verification
Local Node v22.16.0: 63 isolated tests passed, 0 failed (52 prior tests rerun plus 11 new global identity and checkpoint cases). Strict TypeScript 5.8.3 no-emit passed over isolated modules and tests. Actual Ed25519 verification with generated synthetic test key pairs, including tampering, incorrect key, correctly signed fork against pinned digest, stale/replayed checkpoint, namespace omission, membership/counter rollback, allocation mutation and ID/physical alias collisions. Test keys not persisted. Thirteen unchanged local dependency/test Git blobs matched parent repository tree. New tested blobs: registry 7ac7fb6e08cd26bab58b4cc6bb5aecf73be9f678, checkpoint 7243ee16b133d9f20ab70fdf3a9d72614ab2dc14, tests ba90fe327a1c464c695ba956f72aa5d6fa936e8b. Node remains below project minimum 22.18.0; local UID 0, initdb/pg_ctl/psql unavailable. Full joined modules/tests, SQL fixtures, real durable registry, checkpoint high-water mark, atomic rotation and supported project build not verified. No live provider or production secrets.

## UI / manual / release
Existing frontend and user manual unchanged. No live migration, deployment, provider request, credentials or route change. All eleven backend capability flags remain false. Release NO-GO.
