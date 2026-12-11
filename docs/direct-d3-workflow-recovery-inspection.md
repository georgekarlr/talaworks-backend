# Closed D3 recovery inspection

## Goal / decisions
Reuse the D2 owner approval / distinct operator / positive-only recovery model for D3 single and multipart attempts. Add an immutable approval freeze, session-bound opening, and positive evidence record. Only expired reservations after a 120-second additional grace interval are eligible; elapsed time never establishes absence. No deletion, publication, retry, unfreeze or physical/logical reserve release. The recovery gate is constrained false and all new insert triggers remain deny-by-default.

## Cause and before/after
Unmatched durable spends previously remained held without a D3 operator inspection path. New private commands approve one exact pending operation, freeze the attempt, open a session-bound assertion and record positive evidence without converting it into an ordinary acknowledgment. The original applicant cannot proceed through regular mutation or publication while frozen; claims remain unique. The provider inspection adapter reuses the B2 reconciliation functions and full-object SHA-256 verification for single/finished objects.

## Architecture
```mermaid
flowchart LR
 S[Unresolved durable spend] --> A[Distinct owner approval]
 A --> F[Immutable attempt freeze]
 F --> O[Authorized operator opens assertion]
 O --> I[Scoped read-only provider inspection]
 I --> E[Positive evidence record]
 E --> H[Capacity remains held]
```

## Specific logic
1. Require inactive 69-table schema, empty attempts, enforcement off. New three immutable RLS relations (approval, open, evidence); 72 total tables / 59 metered / five reserve tables. Account actual metadata through existing quota meter, not completion-reserve release or additional attempt count. Existing shared provider registry binds positive ID to exact original attempt and denies cross-attempt collision.
2. Approval requires current active organization owner, separate active group Owner/Manager with current step access, exact unresolved operation, no publication or cancellation, original object identity, registered physical binding, expired reservation plus grace interval. No applicant session impersonation. Nine-minute job lifetime; a unique approval permanently freezes attempt. Open requires approved current operator, binds real verified session and fresh assertion, rechecks current roles and pending operation. Observe rechecks session, assertion, evidence and expiry. A missing/expired/negative inspection retains capacity; no job replacement or repeat open. This deliberately conservative policy needs later reviewed job lifecycle/continuation.
3. Ordinary single/multipart attempt helper and insert guards block spends, ordinary acks and publication after freeze. Recovery evidence remains separate from ordinary ack ledger. Provider ID recorded only with positive scoped evidence and registered ownership. No provider mutation, no absence-derived capacity credit. Existing cancellation excludes any attempted reservation.
4. Three fixed signed commands (approve/open/observe), 23 D3 operations total; existing D2 proof unchanged, no public grants or HTTP routes. Strict command/work shapes, one request-owned operation, actor/session rechecks and HMAC evidence. Single inspection requires exact sole object version and full SHA-256 readback; multipart start/part/finish use existing positive reconciliation, with full-object verification at finish. Part acknowledgment only proves provider SHA-1/geometry, not independently verified full-object SHA-256. Read-only inner lane restricts exact scope, request/response deadlines remain trusted injected transport responsibility. No raw provider ID returned by coordinator.
5. Next: verified removal/terminal reconciliation policy and authorization, safe capacity release only after verified terminal evidence, and separate recovery serving configuration. Noneditable never-claimed reservations and already-acknowledged but unpublished attempts are not addressed by this step. Then workflow admission/owner configuration, frontend and consolidated tests.

## UI / limitations
No UI or user manual change. No original filename. No tests, CI, builds, database access, migrations, grants, credentials, live provider calls or deployment. All source unverified and inactive; SQL compatibility, role semantics, freeze lock order, key scope, response bounds, reserve sizing and job expiry handling remain open. No end-to-end recovery, removal, resume, publication or physical capacity release claimed.
