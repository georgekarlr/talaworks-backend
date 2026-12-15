# Phase 49D.7 — storage attempt quota and cleanup accounting

## Goals and baseline
Backend 1610ba50cd3525e95c617bbcdd0258c3e3d5879e, CI 49544236369: 626/626 tests on both Node versions, actual core SQL, selected hosted predicates, quota, enrollment and four observed-lock races passed. Worker 49544236443 passed. No backup feature.

## Cause, before/after and decisions
Earlier quota tests exercised case reservations and destination allocation but not the attempt reserve branches of the actual latest accounting trigger. Extend the rollback-only enrollment fixture with exact 13D10G attempt/dispatch table definitions and D2 transfer/commit definitions, publication/cleanup columns and constraints, exact 13D20B attempt hold geometry and minimal reservation/recovery/removal dependencies. Use an actual applicant draft and existing enrolled BYOS destination. Direct synthetic ledger writes isolate accounting; no real authorization or provider evidence is implied. Test single and multipart holds (69,632 and 81,920 initial bytes for 2 parts), charge initial rows/dispatch/commit against holds, reject full or expired new attempts atomically, finish admitted publication after expiry and release unused hold, retain unresolved attempt reserve and consume recovery metadata, account cleanup metadata without a duplicate release or unrelated hold changes. Independent JSONB row sums and both hold families audited. No new prices, gates, routes or runtime SQL.

## Architecture
```mermaid
flowchart LR
 A[Actual draft / synthetic storage transition] --> T[Exact hosted quota trigger]
 T --> U[Logical row charges]
 T --> H[Attempt + case completion holds]
 H --> P[Publication releases unused hold]
 H --> R[Unresolved work retains hold]
 U --> V[Independent audit]
 P --> V
 R --> V
```

## Implementation
1. Extend prior isolated rollback branch after enrollment, retaining race branch unchanged.
2. Install selected ledger DDL and explicitly minimal dependencies, attach existing quota trigger; no storage admission/guard grant changes.
3. Exercise admission, hold consumption, expiry, publication, recovery and cleanup bookkeeping; compare actual final counters to independent sums.
4. Run backend review CI; next verify full canonical storage domain transitions and trusted removal evidence through real functions, not direct fixture writes. Existing UI design/manual unchanged.

## Limits
CI pending. Direct trusted fixture writes do not test canonical spend/observe/publish/removal authorization, physical storage capacity, actual provider evidence or full ledger constraints/object registry. Synthetic cleanup observation is only accounting input, not verified deletion. Full hosted migrations, real storage and payment activation remain unverified. No actual provider, user records, live database changes, deployment or service activation.
