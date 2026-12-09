# 13D9B — canonical operation and attempt lifecycle

2026-12-10. Predecessor 13D9A 6cc2a475c3f27dd5ca785a7368eb01a4ab0d37cc.

## Goals and decisions

Continue Option B (canonical publication and bounded uncertainty) as the proposed implementation direction following the user's instruction to proceed. This is not approval to activate production, remove migration interlocks, accept unverified behavior or silently waive any existing acceptance gate. Existing Cloudflare, Supabase and B2 only. No Google Drive, new infrastructure, tests, CI, builds, live verification or deployment.

Before: separate applicant/output reservation claims and multipart ledger, plus an inactive strict hosted recovery candidate. After: an inert shared SQL attempt/operation foundation for single and multipart attempts. Existing canonical tables/functions remain unchanged. The existing API-only production boundary remains unchanged.

## General and specific logic

- [SQL candidate](sql/hosted-canonical-attempt-13d9b.sql) adds private per-attempt immutable-intent fields (reservation type, canonical submission/draft and actor/session, destination/mode/fingerprint, opaque object, revision, expected bytes/hash/MIME, expiry, single/multipart). Unique reservation and object constraints within new ledger; existing cross-ledger identity/authorization and quota checks must be enforced by later transactional integration. No row creation API or migration applied.
- Internal spend procedure locks attempt row, enforces fresh expiry, exact sequence, one unresolved operation, immutable operation ID and argument digest. Duplicate exact operation returns false, never permission to dispatch. Changed duplicate rejected. Single put once; multipart start, sequential geometrically exact parts, finish once. Durable commit acknowledgment is required before provider call. An outstanding spent record with lost response is treated as unresolved; no automatic retry, expiration reset or cleanup.
- Internal observation binds exact attempt/operation/intent/result digest and physical provider ID. Acknowledged duplicate returns false (not dispatch); conflicting evidence denied. Store known immutable generation after put/finish, store exact multipart provider ID on start, require it for subsequent operations. Stored means observed, NOT hash-readback verification or canonical publication. Positive observation wrapper must independently validate provider provenance, exact response and actor/target scope before invoking it. Unknown transition freezes affected attempt; no late observation/recovery path added yet.
- RLS on both tables, invoker functions, revoke direct privileges from ordinary API roles, no grant or policy. Mandatory unconditional interlock and final rollback. Effective role/owner/default ACL review and canonical wrappers remain required. No direct client input to these primitives.
- Do not treat this additive ledger as independent quota or proof of remote terminal behavior. The next phase must lock the canonical destination and existing reservation/attempt rows, preserve existing capacity holds, impose uncertainty admission bounds and integrate attempt creation/spend with actual authorization in one transaction. Cross-table uniqueness, migration of existing state, no alternate writers and exact canonical publication must be resolved. No unknown-state release or provider deletion.
- No new UI, no filename disclosure, no manual update because no user workflow changed.

## Architecture

```mermaid
flowchart TD
 R[Existing canonical reservation and claim] --> A[Shared private attempt ledger]
 A --> S[One-use operation spend]
 S --> P[Future exact provider adapter]
 P -->|Positive observation| O[Observed generation or part]
 P -->|Uncertain| U[Frozen attempt and retained hold]
 O --> V[Future verified canonical publication]
 U --> C[Future private reconciliation]
```

## Cause and solution

A provider operation cannot participate in a PostgreSQL transaction. Persist the exact single-use intent before dispatch, isolate physical attempts, and retain uncertainty rather than retransmit. A recorded generation does not itself publish an attachment; existing domain authorization and readback integrity remain mandatory.

## Implementation sequence

1. Add private canonical attempt and dispatch foundation (this increment).
2. Integrate atomic reservation, capacity and uncertainty accounting plus exact canonical claim/identity wrappers (13D9C).
3. Integrate immutable provider attempt isolation and single transfer readback/commit, then multipart.
4. Implement private evidence-based reconciliation and cleanup; never reclaim uncertain capacity on absence alone. Review restore controls and bounded availability.
5. Complete actual hosted machine role/credential prerequisites and production serving registration only after enforceable guarantees; use existing UI and update manual only when workflow changes.
6. Finished-product testing and fix discovered bugs.

Untested draft. No production SQL execution, live provider operations, credentials, feature flags, new environment or deployment. Production remains API-only. This increment intentionally does not implement quota, actor verification, canonical publication, retirement or release.
