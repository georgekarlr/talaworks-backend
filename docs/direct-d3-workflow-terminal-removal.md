# Closed D3 terminal removal and capacity reconciliation

## Goal and decisions
Separate destructive authorization from inspection. Restrict first terminal path to positively recovered, unpublished final objects (single put or multipart finish). No unfinished upload cancellation, committed-file deletion, automatic expiry sweep, provider absence inference or retry. Separate owner confirmation, current operator/session, durable one-use removal spend, exact positive deletion acknowledgment and post-delete absence are required. All insert denials and hard-off gates remain.

## Cause / before and after
Previous recovery freezes and records evidence but retains charges forever. Add immutable approval, spend and terminal records, exact evidence and attempt binding, and atomic terminal bookkeeping settlement. Only terminal marker plus zero hold excludes physical reservation bytes, field slot and held attempt bytes/count. Preserve original identity, recovery evidence and actual logical DB charges. Owner/Manager recovery scope is rechecked; no applicant revision change or published attachment removal.

## Architecture
```mermaid
flowchart LR
 E[Recovered final evidence] --> A[Separate owner confirmation]
 A --> T[Exact operator target]
 T --> S[Durable removal spend]
 S --> D[Future dedicated cleanup adapter]
 D --> V[Positive deletion and verified absence]
 V --> R[Immutable terminal receipt]
 R --> C[Settle remaining hold and release admission charge]
```

## Specific logic
1. Require inactive 72-table prerequisite and recovery gate; add three private RLS immutable relations and hard-false removal gate. Proposed 75 tables / 62 metered / five reserve tables. Meter actual records, settle unused transfer hold atomically through a separate reserved_bytes-only trigger. Existing used_bytes accounting preserved.
2. Recovery job must have positive final evidence, exact still-pending frozen operation and registered provider identity. Recheck current owner and separate authorized operator, destination binding, expired reservation and no publication/cancellation. Separate approval lasts nine minutes; spend is unique, binds operator session and operation/intent. Terminal must match all keys. No reuse or automatic retry.
3. Terminal record is the only new release predicate, paired with zero completion hold. Update existing destination charge, field-slot and attempt admission computations; retain cancellation and publication predicates. Reservation pages project removed (cannot cancel). Original receipt and object registry remain immutable.
4. Add injected one-use TS coordinator requiring exact positive delete acknowledgement AND exact post-delete absence, HMAC-bound to operation/target; no provider adapter implementation or signed dispatch registration yet. Existing B2 removal adapter treats prior absence as success, so it cannot be used directly without an explicit positive-deletion boundary. Separate cleanup credential and route required. SQL trusts future signed adapter attestation and cannot verify provider bytes or absence independently.
5. Next: dedicated cleanup adapter that rejects prior absence, bounded recovery/removal serving, signed commands, expired-job/reconciliation policy, committed attachment removal lifecycle and unfinished-session cancellation. Then workflow admission/owner configuration, frontend, consolidated testing.

## UI / limitations
No UI/manual change, no filename. No tests, CI, builds, DB access, migration, grants, credentials, live provider calls, deletion or deployment. Source only, all gates closed. SQL compatibility, lock ordering, terminal trust boundary, provider quiescence and reserve adequacy unverified. Positive recovered final object and permanent freeze are necessary but do not alone establish universal provider quiescence; require trusted cleanup review before activation. No release for already absent, unknown, non-final, committed or expired-job cases. No operational removal claimed.
