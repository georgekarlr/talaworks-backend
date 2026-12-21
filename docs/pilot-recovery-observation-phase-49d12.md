# Phase 49D.12 — recovery inspection and observation

## Verified baseline
Commit ec91cfc190c7ffcabc7cbcd589e00be11e62ea84, [CI 49551852513](https://github.com/georgekarlr/talaworks-backend/actions/runs/49551852513) and [Workers 49551852466](https://github.com/georgekarlr/talaworks-backend/actions/runs/49551852466) passed. Removal acknowledgement replay verified in disposable PostgreSQL only.

## Goal, cause and decisions
Prior accounting fixture stored a minimal recovery row without actual inspection/open/observe. Replace it with exact 13D10K table and explicitly synthetic unresolved part. Reuse prior binding projection, real actor, cleanup-owner name and reviewed RLS policies; fixture-only machine predicate models admission, not real machine authorization. Extract exact helper, open and immutability definitions and reviewed 49D8 identifier correction for observe. Positive observation is not provider absence, publication or permission to resume.

| Before | After |
|---|---|
| Minimal recovery row | Exact inspection schema and bound unknown dispatch |
| Synthetic state only | Actual inspection freeze and evidence recording |
| Accounting only | Denial, immutable evidence, exact charge and retained reserve checks |

```mermaid
flowchart LR
 M[Synthetic machine decision] --> A[Actual scope and actor]
 A --> F[Freeze attempt]
 F --> E[Actual evidence observation]
 E --> R[Retain unresolved dispatch and reservation]
 R --> Q[Independent quota and history audit]
```

## Implementation
1. Preserve historical definitions; extend extraction and rollback-only socket-local fixture. Install selected functions and local grants/policies.
2. Exercise wrong machine, client execution, manifest/session/assertion, pre-open observation, mismatched intent/provider, 513-character denial and matching 512-character session.
3. Verify frozen uncertain attempt, unchanged dispatch and reservation, no publication or cleanup, immutable completed evidence, exact positive growth accounting, retained hold and replay denial. Keep removal regression and quota race.
4. Run exact-commit CI before acceptance. Next: staff-output publication; independently review hosted correction, machine authorization and provider evidence before pilot activation.

## UI and limitations
Existing design unchanged: no UI, visible filename, pricing or manual change. No backup product. CI pending. Synthetic dispatch, machine and physical binding inputs; no production signer, full role installation, real object evidence, live mutation or deployment. No hosted migration or feature activation.