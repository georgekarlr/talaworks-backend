# Closed D3 draft attachment retirement and historical preservation

## Goals and decisions
Permit current applicants to detach committed attachments before submitting the unit, not after. Preserve immutable publication, reservation, identity and submitted history. Free the active field slot on detach but retain physical bytes until separate positively verified owner/operator removal. Allow current owners to retire expired, never-claimed reservations in noneditable units without modifying historical answers, states or revisions. No automatic sweep, provider action or live activation.

## Before / after and cause
Previously committed draft attachments could not be detached, and noneditable never-claimed reservations could not be cancelled. New immutable retirement marker distinguishes draft-detached and closed-unclaimed. Read/download and completion count projections omit pre-submission detached attachments; finalized attachments cannot be detached. Existing recovery queue and positive final-object removal accept only the exact detached publication, never an included submitted attachment. Existing budget terminal predicate releases physical bytes only upon positive verified terminal removal. Closed unclaimed retirement releases reservation bytes without a provider operation, because no attempt can exist and subsequent claims are guarded.

## Architecture
```mermaid
flowchart LR
 A[Current editable draft] --> D[Applicant detach]
 D --> M[Immutable marker / revision update]
 M --> F[Free field slot; physical bytes held]
 F --> R[Existing owner/operator recovery]
 R --> T[Verified terminal removal]
 C[Noneditable expired reservation] --> O[Owner confirms never claimed]
 O --> U[Retirement marker / release reservation bytes]
 H[Submitted attachments] --> P[Preserve historical evidence and contents]
```

## Implementation sequence / specific logic
1. Add one private immutable RLS retirement table and hard-false gate; unique reservation and exact composite optional publication FK. All review-only insert denials retained. Meter actual metadata. Proposed 80 tables, 67 metered, five reserve tables. Shared budget lock protects new claim guard and retirement; no provider identity reuse.
2. Draft detach uses current exact applicant editable cancellation scope and revision headers, explicit confirmation, matching attachment/reservation/field, settled publication hold, no recovery job. Increments visit and submission once, unchanged step. Existing detached readback only with refreshed current scope. Hidden fields may be detached by own applicant; no content access. Current and future history read projections, validation counts, reservation replay and destination/receipt discovery respect marker. Existing submitted or historical attachment never removed by this command.
3. Physical recovery only for draft-detached publications, after existing reservation expiry plus grace and separate owner/operator approvals, read-only final evidence and strict verified removal. Existing terminal settlement remains mandatory, even when original publication hold is already zero. No direct provider deletion from detach. Detached status is distinct from removed; slot available while destination bytes still charged. Recovery scope still excludes all other publications.
4. Closed retirement uses explicit owner confirmation and exact organization/reservation, active owner membership, canonical visit/step/unit locks and destination lock, expiry plus 120s, noneditable scope and exact never-claimed registry/receipt predicate. No revision/answer mutation. New immutable marker excludes charge; new attempt guard, reserve replay and resolver deny retired IDs. Owner must know exact reservation ID; authorized closed reservation discovery still pending. Claimed-but-unspent cases held.
5. Two signed operations detach and retireClosed (37 total); ordinary POST /attachments/{attachmentId}/detach with revision headers and JSON confirm true, isolated inspection POST /reservations/retire with organizationId,reservationId,confirm true. Both metadata-only, no provider access or new grants. 24 total endpoint candidates. Existing UI design to be reused later, no user-visible change/manual update.
6. Next: closed reservation discovery, claimed-but-unspent safe reconciliation and historical retention policy, actual quiescence/read-only inspection credential boundary, workflow admission/owner configuration and frontend. Consolidated testing after source completion.

## Limitations
All source unverified and inactive. No tests, CI, builds, database access, migrations, grants, credentials, provider calls, actual removals or deployment. Draft detach requires existing cancellation gate too. Existing job continuation/session limits and unknown outcomes retain capacity. SQL dependency/role and concurrent behavior, physical cleanup quiescence and quota adequacy remain open. Submitted attachments deliberately retain physical content; no historical purge or release policy inferred. No operational completion claimed.
