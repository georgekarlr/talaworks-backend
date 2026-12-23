# Phase 49D.14 — single staff output and approval-release rehearsal

## Baseline and decisions
Backend b4f2700dda19beb4459ebaeb0b48f3ca2379583a, [CI 49556919703](https://github.com/georgekarlr/talaworks-backend/actions/runs/49556919703) and [Workers 49556919655](https://github.com/georgekarlr/talaworks-backend/actions/runs/49556919655) passed. 49D.13 validated staged multipart publication, not applicant release. Reuse the same output draft at its next revision, with two files allowed in the synthetic rule. Use actual later release-candidate draft/transfer contexts rather than the earlier staging definitions. Extend the exact-definition extractor with canonical single-record/single-publish, release and visibility routines; retain old catalog comparison scope.

| Before | After |
|---|---|
| Multipart staged output only | Single transfer on next draft revision |
| No release row in metered fixture | Exact release DDL, trigger and independent meter |
| No applicant visibility test | Empty staged list, exact approved redacted list and outsider denial |
| No integrated release guard | Atomic approval/release and immutable output assertions |

```mermaid
flowchart LR
 A[Staged multipart] --> B[Single record and publish]
 B --> C[Two committed staged files]
 C --> D[Staff confirmation and approval]
 D --> E[Atomic release and case approval]
 E --> F[Authorized redacted applicant list]
 C --> G[Applicant sees no files]
 E --> H[Immutable released rows and retained capacity]
```

## Implementation
1. Extract actual single record and publish, output release and list; use exact later context definitions and original quota trigger. Add release relation and meter coverage.
2. Seed synthetic admitted single reservation, actual spend/record; deny wrong intent/overlong generation; check matching 512-character generation, atomic record and single receipt after paid term expiry.
3. Verify staged files invisible, wrong actor, plain approval, missing confirmation, stale revision, pending cleanup and invalid reason denied; check no release or quota mutation.
4. Verify actual atomic approval and release, exact two-file redacted applicant list, outsider denial, immutable released rows and independent unresolved hold. Run CI before further advancement.

## UI and limits
No UI redesign, user manual change, displayed filenames or new pricing. Synthetic rule registration, reservation admission, physical binding, runtime and private transfer bridge; not full hosted rule publication or machine JWT proof, not real download or provider I/O. Only disposable rollback suite changes; no live gates, permissions, migrations, deployment or activation. Historical SQL untouched. CI pending.