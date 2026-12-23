# Phase 49D.13 correction — independent applicant case

## Verified failure and cause
Backend d9f24b353320bdb90dd6958bd9c2a4351de25a3a, [CI 49556287904](https://github.com/georgekarlr/talaworks-backend/actions/runs/49556287904): both Node jobs and billing SQL passed; [Workers 49556287590](https://github.com/georgekarlr/talaworks-backend/actions/runs/49556287590) passed. Core SQL passed the earlier enrollment, accounting, multipart, applicant publication, removal and recovery checks. The new staff-output setup failed at data_create_draft: Existing draft (40001). The recovery applicant already has an open draft in this organization/group. The existing one-open-draft invariant correctly denied creation; no staff-output publication result was reached.

## Goal and decisions
Preserve the original draft, unresolved attempt and existing outsider test account. Add a fourth synthetic verified applicant and session only in the disposable storage-accounting fixture; bootstrap with the real session RPC and include that applicant in the original allowlist before the first rules publication. Reuse the same tenant and destination to preserve meaningful shared capacity assertions. Explicitly test duplicate-draft denial, then create and submit the new applicant's case and start staff review. Assert original draft unchanged, new case distinct, new applicant correct and case in review. Separate canonical spend and observe into ordered statements rather than depending on SQL boolean evaluation order.

| Before | After |
|---|---|
| Second draft for recovery applicant | Separate eligible applicant with independent case |
| Existing draft invariant blocked fixture | Explicit denial test preserves the invariant |
| Spend/observe combined expression | Ordered statements |

```mermaid
flowchart LR
 A[Existing recovery applicant] --> B[Original draft retained]
 A --> C[Second draft denied]
 D[Independent fixture applicant] --> E[New submitted case]
 E --> F[Authorized owner review]
 F --> G[Staff-output publication rehearsal]
 B --> H[Independent hold accounting]
 G --> H
```

## Implementation and acceptance
1. Seed the isolated account/session and use real bootstrap and allowlist commands.
2. Verify duplicate denial and original draft preservation.
3. Create a separate submitted case, exercise canonical operations in order and retain all publication, receipt, revision and capacity assertions.
4. Run fresh exact-commit CI before declaring staff-output acceptance.

## UI and limitations
No application or UI change, visible filenames or manual change. Historical migrations, real security guards and prior recovery assertions unchanged. CI pending. The provider binding, pre-admitted reservation and privileged disposable bridge remain synthetic; no actual machine-token verification, provider I/O, applicant release, hosted migration, production permission change, deployment or activation.