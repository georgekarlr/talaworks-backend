# Inactive D3 conversation and owner step-assignment serving

## Goals and decisions
Provide visit-scoped applicant/staff message pages and sends, preserving typed official events and outcome directions. Provide owner-only assignment roster, exact detail and confirmed revision-bound selection for a sealed version. Reuse canonical SQL and existing applicant/staff/inspection serving surfaces; no provider access, sender identity disclosure or activation.

## Before / after and cause
Private conversation and assignment SQL existed without fixed signed HTTP operations. Four conversation operations and three owner assignment operations now enforce strict shape and scope. The operation chooses applicant/staff context, not user JSON. Staff page filtering and current assignment checks remain canonical. Owners use exact current group revision and existing group-grant membership; no role creation or elevation.

## Architecture
```mermaid
flowchart LR
 A[Applicant] --> C[Applicant conversation]
 S[Assigned staff] --> D[Staff conversation]
 C --> P[Canonical visit history and message ledger]
 D --> P
 O[Group owner] --> R[Eligible staff roster / assignment detail]
 R --> W[Confirmed version-specific selection]
 W --> G[Existing revision, audit and access checks]
 G --> D
```

## Specific logic and steps
1. Require inactive applicant/staff and quota review prerequisites; add constrained-false conversation and assignment serving flags. Signed RPC checks exact operation and role gate, context actor/session; existing canonical chat, history, lifecycle and assignment gates still apply. No grants.
2. Conversation page requires exact org/group/application/visit, nullable descending safe-integer cursor and limit 1..10, canonical current eligibility/frozen-history/assigned-step restrictions. Current step and canSend projected; closed visits read-only except canonical original message-key replay. Message send exact same visit, current assigned step, stable requestKey and nonblank body <=2000 characters; replay only canonical exact sender/body/step. No browser official event creation. Strict edge validates descending sequence, unique entry IDs, typed official status/submission references, author/mine and message versus system shape; outcome directions only on transition/status events, no sender IDs, email or raw principal information. No file or outcome-document upload.
3. Owner roster exact org/group/sealed version, current Owner role and active membership; only Manager/Processor/Approver grants and current member_of, IDs and role only, ascending UUID cursor 1..10. Use existing group directory for display names if separately authorized. Detail delegates canonical default all and exact staff scope. Set requires explicit confirm, exact group revision, mode all/selected, <=128 unique step UUIDs (empty selected means no access; all requires empty IDs). Canonical SQL validates same version steps, canonical order, existing grant and membership; increments group revision and audit. Edge verifies returned selection as a set and next revision. Existing larger assignments may exceed detail bound and fail closed; no silent truncation. No self-assignment or owner role change.
4. Four chat POST routes /api/v1/workflow-applicant/chat/page and /chat/send, same paths under /api/v1/workflow-staff. Three owner POST routes /api/v1/workflow-attachment-recovery/owner/assignments/roster, /detail, /set. One exact signed RPC each; no provider lane or credential loader. Small read requests <=1 KiB, sends <=12 KiB, assignment set <=8 KiB, ordinary 16 KiB signed envelope unchanged. Conversation response <=64 KiB, assignment <=16 KiB. All role-specific serving factories remain unmounted.
5. Proposed inventory unchanged 81 tables, 68 metered, five reserves; 75 signed operations, 62 endpoint candidates. No new data relations.
6. Next: lifecycle composition and dependency review, frontend integration using existing group management and application/conversation UI, then consolidated testing and corrections. Actual distributed fencing authority remains deployment blocker.

## UI and limitations
No current UI/manual change or original filename. Existing UI design to be reused. No tests, CI, builds, migrations, grants, live provider calls, message sending, staff assignment changes, activation or deployment. SQL/TS compatibility, exact event shapes, concurrency and authorization remain unverified. Assignment roster returns only IDs and role; no new staff identity lookup or grant editor. No operational feature claimed.
