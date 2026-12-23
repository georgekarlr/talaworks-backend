# D3 Phase 40 — publication inventory retention

## Goals and decisions
Retain successful and unresolved signed publication attempts in an ordered, transaction-bound inventory; replay against a separately supplied count/head commitment. Extend only the disposable signed fixture and inactive pure review. No operational authority, production migration or external I/O.

## Specific cause and solution
Before: Phase 39 verifies materialized snapshots and individual publication evidence, but individual lookups do not detect omission of unresolved competitors. After: every durable submission and successful record insertion appends an immutable event in the same transaction; failed commits roll back their event. SQL binds event fields to exact attempt metadata and uses the existing anchor lock for serialization. TypeScript independently derives the stream-specific hash chain and compares every row and attempt/record projection. An independent expected synthetic event list detects coherent omission in the rehearsal.

## Architecture
```mermaid
flowchart LR
 A[Signed attempt insert] --> L[Anchor lock]
 B[Record insert] --> L
 L --> E[Append inventory event]
 E --> S[(Immutable inventory)]
 P[Independent expected count and head] --> V[Pure inventory replay]
 S --> V
 R[Attempt and record projections] --> V
 V --> U[Committed and unresolved inventory]
```

## General and specific logic
1. Domain-separated SHA-256 genesis binds the stream; each step binds ordinal, prior digest, event kind, attempt UUID, proposal digest, record digest and revision.
2. Submissions must target the next revision; only an exact previously submitted attempt may commit. Competing attempts sharing signed record bytes remain distinct. Unresolved is not rejection or retry permission.
3. Fixture triggers run within submission/publication transactions; immutable table, unique kind/attempt and metadata foreign key enforce local retention.
4. Reconstruct the expected five events from independently known synthetic submission vectors; compare full post-restart rows and independent attempt/record projections. Test rollback, prohibited mutation, and unresolved retention.
5. Add pure regressions for coherent omission, order/link changes, fabricated projections and invalid transitions.

## UI and manual
No customer-facing UI, visible filenames, or user-manual changes; adopt existing architecture. No production activation.

## Verification and limits
Phase 39 verified: 556/556 per supported Node version; 6/6 persistence suites (run 49385402202). Phase 40 CI must pass before claiming verification. The expected inventory commitment here is an independent test vector, not a durable authenticated external pin. A database owner can bypass fixture protections; completeness against a malicious publication source needs independently retained authenticated inventory commitments and operational custody. The inventory review does not itself verify signatures, acquire evidence, advance operational trust, or grant retries. Existing Phase 39 review remains separate. Next: independently anchor inventory progression and compose with trust-pin advancement before operational boundaries.

### CI correction
Run 49386118815: 561/561 on each Node version; five of six PostgreSQL suites passed. The signed fixture failed parsing because two regex constraints were corrupted by replacement-string interpolation during authoring. Restore literal regex terminators and remove duplicated transaction tail. Re-run all checks; do not mark Phase 40 verified until successful.
