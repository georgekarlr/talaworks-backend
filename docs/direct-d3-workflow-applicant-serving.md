# Inactive D3 applicant lifecycle serving

## Goals and decisions
Expose applicant-only admission discovery, initiation, draft save, explicit submit, preparation guide and own current/history projections. Reuse exact canonical lifecycle functions and sealed form/conditional validators, not a parallel state machine. No client-selected staff access or provider lane, no deployment. Applicant route family uses separate serving/admission instance without provider secret loaders.

## Cause / before and after
Canonical private SQL supported lifecycle and history but lacked signed serving endpoints. Ten fixed commands now pin applicant access in SQL, validate exact inputs and bounded response projections, and preserve revision and application request-key rules. Draft writes additionally check the current step revision under the shared budget and visit locks. Attachment evidence stays with its existing storage routes; answers cannot substitute for committed attachment evidence.

## Architecture
```mermaid
flowchart LR
 A[Authenticated applicant] --> R[Applicant-only admission / exact route]
 R --> S[Signed fixed command]
 S --> L[Canonical lifecycle and current access]
 L --> V[Sealed form and revision validation]
 L --> P[Own journey/visit/unit projections]
 V --> C[Draft or submitted snapshot]
```

## Specific logic and implementation
1. Add hard-false applicant serving gate, prerequisite owner activation review and quota review constraints; reuse fixed signed RPC, proof actor/session/nonce expiry. Metadata-only applicant family /api/v1/workflow-applicant, distinct from inspection, cleanup, owner and ordinary attachment routes. Separate factory, default candidateReviewed false, existing origin/auth/deadline/rate/session checks, only exact SQL lane. No provider key loader or provider access.
2. admission: exact org/group, active org/group, current native eligibility, exact sealed admission, local readiness and legacy exclusion; return version/title and no-repeat canStart. Start requires confirmation and stable requestKey, exact admitted version; existing SQL handles replay, creates first visit/step/primary unit. Guide delegates canonical authorized published preparation guide; guidance gate remains required. No arbitrary foreign configuration.
3. save/submit: exact org/group/application/visit/step/submission, visit/step/submission revision, scalar answers object; submit requires confirmation. Shared budget lock serializes attachment state changes, existing canonical editability, applicant ownership, visibility, completion and required attachment validators remain authoritative. Receipt matches exact scope and +1 visit/unit and submit +1 step. No automatic replay of save/submit; re-read unit after uncertain response. Existing start key replay can return current first-unit receipt.
4. journeys/visits/steps/units page: current authorized applicant only; existing canonical history functions, stable UUID or sequence cursor 1..10; page max 64 KiB, exact page/item scopes and monotonically ordered cursor. Unit detail exact scope, explicit history boolean selects canonical current/history read; conditional projection preserved. Existing history gate, current eligibility and frozen-visit exclusions retained, not a new lifetime access guarantee. Guide/detail <=1 MiB via previously bounded large JSON reader; existing ordinary response limits unchanged. Read-only projection fields validated at edge; nested form and condition semantics remain canonical SQL responsibility.
5. Requests <=1 KiB except save/submit <=14 KiB, answer JSON <=12,000 bytes, signed envelope unchanged 16 KiB; canonical PostgreSQL JSON size may reject near bound. No arbitrary provider IDs/attachment evidence accepted as commands. Ten operations / ten POST endpoints: admission, start, draft/save, submit, journeys/page, visits/page, steps/page, units/page, units/detail, guide. Proposed 81 tables / 68 metered / 59 signed operations / 46 endpoint candidates. No new table, grant, route mounting or activation.
6. Next: staff lifecycle serving with exact step assignments, additional requests, acceptance, route projection and transitions; then scoped conversation, frontend integration and consolidated verification.

## UI and limitations
Reuse existing design in frontend; no current UI/manual change or original filename. No tests, CI, builds, database access, migrations, grants, provider requests or deployment. All gates remain disabled; source only. SQL/TS dependency compatibility, historical eligibility, nested projection schema, exact locks, gateway limits and concurrent behavior remain unverified. Native applicant guide requires existing guidance gate. Exact group ID is required for admission discovery; group listing remains separate. Actual distributed fencing authority remains a deployment blocker for cleanup. No operational lifecycle claimed.
