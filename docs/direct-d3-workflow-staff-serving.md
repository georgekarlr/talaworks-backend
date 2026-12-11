# Inactive D3 staff workflow lifecycle serving

## Goals / decisions
Expose staff-only group review queue, authorized steps and units, current/history unit detail, sealed additional template discovery, confirmed additional requests and acceptance, available routes and confirmed transitions. Reuse existing canonical lifecycle functions and assigned-step checks; no alternate state machine, access selector or provider secrets.

## Cause / before and after
Canonical staff SQL previously lacked a fixed signed serving path. Add nine commands with strict scope/result contracts and independent hard-false gate. Share applicant projection validators only for identical shapes; independently reject draft answers and draft visibility on staff detail. Current unassigned steps remain redacted by canonical staff summary and transition projection. Additional template discovery returns only form ID and title for the exact assigned in-review step.

## Architecture
```mermaid
flowchart LR
 S[Authenticated staff] --> A[Staff-only route / signed command]
 A --> C[Canonical group and assigned-step access]
 C --> Q[Review queue / sealed detail]
 C --> R[Additional request / acceptance]
 R --> V[Required accepted units and operational routes]
 V --> T[Confirmed revision-bound transition]
 T --> P[Scoped redacted receipt]
```

## Specific logic and implementation
1. Require inactive applicant serving and quota review prerequisites. Add constrained-false staff serving flag; exact actor/session/proof context and fixed operation matrix. Separate staff-only candidate factory/admission instance, existing origin, auth, rate limit, deadline, response collection and final session verification. No provider lane or credential loaders.
2. Visits/steps/units use canonical group staff role, exact assigned-step filter, no self-review, current history context and frozen visit exclusion. Stable UUID/sequence cursors 1..10. Unit detail selects current/history by explicit flag, canonical SQL redacts non-submitted answers and conditional visibility, edge parser independently rejects such leakage. Staff sees neither foreign destination visit contents nor unassigned current-step identifiers through these projections. Current eligibility/permissions remain authoritative.
3. Additional template page requires active visit, assigned in-review step and sealed allowed additional templates. Returns only IDs/title, current revisions; no foreign template data. Additional request uses existing request-key and original visit revision, required boolean, <=2000-character instructions and explicit confirm; no new step revision requirement on this operation because canonical original request key is visit-revision-bound and can replay a later state. Acceptance requires explicit confirm, exact visit/step/unit revisions, submitted state, canonical acceptance and current assigned-step access. Readback after uncertainty; no auto retry.
4. Available routes uses canonical readiness, conditional route order, exact role and current applicant eligibility/target acceptance. Outcome directions available flag retained; outcome documents remain false. Transition requires exact route/source IDs, original visit and step revisions, request key, explicit optional closure boolean and confirm, direction mode none/default/custom with bounded directions. Delegate canonical 12-argument transition and original receipt replay without pre-requiring active visit. Only same-visit next unit receipt if current assignment permits; no target visit receipt on cross-group transition. Required submissions must be accepted; optional unresolved units need explicit closure.
5. Nine signed ops and POST endpoints under /api/v1/workflow-staff: visits/page, steps/page, units/page, units/detail, templates/page, additional/request, units/accept, routes, transition. Inputs <=1 KiB except additional/request and transition <=12 KiB; signed envelope unchanged 16 KiB, page/route results <=64 KiB and detail <=1 MiB via prior bounded reader. Large route lists fail closed rather than truncate. No new tables or grants: proposed 81 tables / 68 metered / 68 signed operations / 55 endpoint candidates.
6. Next: scoped applicant/staff conversation serving, owner staff assignment configuration, lifecycle composition review and frontend integration, then consolidated tests and corrections. Actual distributed fencing authority remains deployment blocker.

## UI and limitations
Existing UI design reused later, no current UI/manual change or original filename. No tests, CI, builds, migrations, grants, live provider requests, deployment or activation. All gates remain disabled. SQL/TS compatibility, exact response schemas, concurrency and role enforcement unverified. Staff assignment management is not exposed by this change; canonical assignments must already exist. Template listing is summary-only. Available routes returns bounded full canonical list, not a paginated subset. No operational review or transition claimed.
