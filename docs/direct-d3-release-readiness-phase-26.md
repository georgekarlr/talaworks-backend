# D3 release readiness — phase 26: historical checkpoint publication candidate review

## Goals and decisions
Continue from 8636c39ad6f6a0d0a95a2c95702eb324f8658935. Implement an inactive immediate-predecessor continuity review before any canonical checkpoint publication. Verify actual Ed25519 candidate signatures using the existing Phase 22 verifier, and derive registry coverage and manifests through Phase 23. Preserve exact historical observations, not only counters and latest outcomes. A proposed candidate digest is derived from its record, not an independently trusted current head; the independent trust pin is the predecessor. No publish API, issuer, durable CAS, real key or operational permission. Keep manual-only CI and existing release gates.

## Cause / before and after
| Concern | Before | Candidate review |
|---|---|---|
| Advancing checkpoint count | Nondecreasing counters | Exact historical commit prefix |
| Attempt inventory | Count and digest | Same lane, immutable request, observation prefix |
| Handoff evidence | Latest inventory digest | Exact metadata, history and positions prefix |
| New observations | Supplied order | No backdating into previously checkpointed ordinals |
| Proposed revision | Signed latest reference | Independent pinned predecessor and exactly one successor |
| Signed manifest | Supplied current manifest | Derive coverage for both immediate snapshots; supplied joined digest still requires full replay |

## Architecture
```mermaid
flowchart LR
 T[Independent predecessor pin] --> P[Exact predecessor signed manifest]
 B[Prior projection and inventory] --> P
 R[Global allocation prefix] --> P
 A[Candidate projection and inventory] --> N[Derived candidate manifest]
 R --> N
 P --> C[Append-only history checks]
 N --> C
 S[Signed candidate] --> C
 C --> D[Candidate references only / execution disabled]
```

## General and specific logic
- Snapshot decoded inputs with existing bounded Phase 18 copier; exact top-level fields trust, registry, history, before, after, now. Caps inherited: 4096 allocations, 128 revisions/namespaces, 512 commits per namespace, 256 attempts per lane, 128 observations/handoff entries, aggregate snapshot limits. Trust pin contains stream, issuer, canonical public key, expected predecessor revision/digest; allow genesis revision 0 only with exact pinned genesis digest and empty prior coverage. Require exactly one next revision, full signature chain, immutable registry prefix and verified signed candidate validity at supplied trusted clock. Historical predecessor expiry permitted; candidate must be current. Do not infer current publication from candidate signature. Return frozen expected predecessor, canonical candidate signing message/digest, registry head/count and expiry, execution disabled.
- Derive prior manifest from exact old registry prefix and prior namespace projections; compare canonical signing bytes to pinned predecessor body. Derive next manifest from entire supplied registry and next projections, verify candidate with existing lifecycle verifier. Membership and namespace coverage remain fixed for existing namespaces, new namespaces allowed only with corresponding allocations. The per-snapshot joined digest is a supplied reference, not recomputed here. Full joined replay of both snapshots via Phase 21/23 remains mandatory before a future authoritative adapter.
- For every existing namespace, require exact namespace ID/revision and prior commit prefix. Both lane inventories keyed by attempt ID; every prior attempt remains in its original lane with byte-equivalent canonical request and exact observation prefix. No truncation, replacement or reordering. Existing handoff cannot disappear; metadata, event history and position prefixes immutable. Newly appended positions must be nondecreasing, within current commit count and at least old commit count. Equality represents after old last commit, not wall-clock time; conservative rule may hold late records with earlier claimed positions. New namespace position bounds checked. Unknown attempts can gain observations and become final rejection/committed references only under existing replay; do not erase original uncertainty. Preserve conflicting evidence.
- This review validates immediate predecessor continuity, not actual durable all-history retention: older signatures are verified, earlier full snapshots are not replayed. Old projection coverage and raw replay do not establish complete joined state, actual provider timestamps, actor/session/credential authentication or full lane chronology. Prior and candidate joined digests are supplied, and independently pinned predecessor and clock must come from trusted external sources. Does not authenticate a live owner, revoke tokens, prove drainage or reserve a real ID. No SQL migration or change to publication fixture in this phase.

## Implementation sequence
1. Verify isolated continuity and signature regressions and exact repository sources. Run all pending full joined suites on supported Node and six PostgreSQL 16 rehearsals before expanding authority.
2. Compose full joined replay for both prior and next snapshots; derive joined digests from replay rather than accept them. Add full historical snapshot and allocation chronology proofs, reserved-unused identity states and membership transition policies.
3. Design authenticated durable predecessor acquisition and canonical publication transaction: bind actual complete snapshot generation, verify candidate signature outside write transaction, compare same immutable snapshot/generation, predecessor and validity under lock, append signed record and advance high-water atomically. Reconcile ambiguous publication by exact read-only lookup, never retry automatically. Define independent trust pin update, signer custody, key rotation and crash recovery. The existing synthetic SQL snapshot digest is not equivalent to canonical signing bytes.
4. Verify all writer paths, exact cleanup-spend and independent evidence before any operational issuer or release approval.

## Executed verification
Node v22.16.0: 80 isolated tests passed, 0 failed (72 existing tests rerun and eight new cases). Strict TypeScript 5.8.3 no-emit passed on all 20 isolated module/test files. Generated in-memory synthetic Ed25519 key pairs exercised actual signature verification; no keys persisted. New coverage: valid successor and genesis, pinned predecessor substitution, correctly signed prior receipt/handoff evidence rewrite, monotonic backdating, unresolved attempt omission, bad signature, expiry and manifest mismatch. New tested blobs: module 9468a1088ea08d64a9f5eb369540dd2a8ddaad14, test 05ec7c1639faf23ed539516b4a3bf20a9182ed16. Full joined composition and database execution remain pending, Node below project minimum 22.18.0, UID 0, psql unavailable. No durable CAS or real signing/publishing service. All 11 release flags remain false.

## UI/manual/release
Existing UI and user manual unchanged. No live migration, provider operation, credential change, deployment or production route. Release NO-GO.
