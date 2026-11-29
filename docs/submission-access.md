# Submission identity, authorization and lifecycle — backend implementation plan

Updated: 2026-11-29. Status: planned, not implemented. Coordinate with the [frontend current implementation plan](https://github.com/georgekarlr/talaworks/blob/main/CURRENT_IMPLEMENTATION_PLAN.md).

## 1. Goals and decisions

TalaWorks is submission-first: external document preparation, configurable services, grouped submission queues, applicant communication, file review, workflows, tracking, final release and records. The backend must enforce all identity, access and lifecycle rules independently of frontend state. Use Supabase Cloud Auth and PostgreSQL initially; retain portable migrations and API contracts for future self-hosting. Customer-owned object storage or approved file gateways remain independent. Citizens/external applicants are not billable organization members.

## 2. Identifiers and relationships

| Field | Contract |
|---|---|
| submission_id | Server-generated UUID, immutable globally unique primary key; use in protected exact case routes and related records |
| tracking_number | Unique, randomly generated human-readable receipt reference, assigned at successful submission; public status lookup only |
| organization_id | Immutable tenant ownership, verified on all queries |
| applicant_user_id | Verified authenticated owner/principal, not a contact field or tracking reference |
| submitted_by_user_id | Actual actor who created/submitted the case; may differ from applicant when authorized delegation exists |
| service_id/service_version_id | Stable service and frozen version used for grouping and requirements |
| workflow_instance_id | Stable process instance tied to the case |
| revision/version | Optimistic concurrency and immutable review/file version references |

Use database uniqueness constraints on IDs and public references; generate tracking references with a cryptographically secure random generator, handle collision with bounded retry and never encode PII. Index organization/status, organization/service, assignment, applicant owner, deadline and reference lookup as needed. Prefer composite tenant-aware foreign keys and constraints for child entities; a child cannot reference a different tenant's case or service. Never recycle IDs or create a new ID on revision, resubmission, transfer, release, archive or restoration. Distinguish submission ID from storage object key; neither is an access token.

Use canonical application identity across frontend, backend and future node migration. Preserve legacy IDs and tracking references with explicit mappings and foreign-key migration if importing local demo records. Do not infer verified ownership solely from legacy name/email. Import demo records only through approved migration; never promote them into real official submissions by changing a flag.

## 3. Proposed schema and authorization data

Design versioned SQL migrations for:
- organizations, profiles/auth identity mappings, memberships, roles, permissions, role grants and service/unit/case assignments;
- services and immutable published service versions, requirement definitions, workflow definitions and versions;
- submissions, applicant ownership/delegation grants, form response revisions, case workflow instances, status transitions, task assignments;
- requirement instances, attachments and immutable attachment versions, review decisions, revision requests, applicant-visible messages, internal notes, final output versions and release/acknowledgment events;
- removal/withdrawal requests, tombstones/retention state, legal holds, disposal authorization, audit events and idempotency records.

Define actual columns and constraints after inspecting the frontend contracts. Store minimal contact data and protect it separately from public projection. Keep private storage descriptors and credentials server-side. Audit and history records have restricted access and retention; do not put raw sensitive documents or unnecessary contact data into audit logs.

## 4. Access model

Use deny-by-default action authorization, scoped to a verified principal, organization, membership/ownership, allowed service/unit/assignment, capability entitlement, current workflow stage and applicable retention restrictions. Resolve from authoritative database grants, not the client-selected role or user-editable profile metadata. Check revocation and membership freshness on protected operations. Staff administration does not automatically imply unlimited private case access. Platform administrators are not granted unrestricted access by default.

| Permission | Required scope and meaning |
|---|---|
| submissions.view | Read authorized cases only; include child records according to visibility |
| submissions.process | Execute allowed review, revision and workflow commands for scoped cases |
| submissions.assign | Assign/transfer authorized cases to eligible members |
| submissions.approve | Authorize a permitted decision at the required stage |
| submissions.release | Release a permitted approved output or decision |
| submissions.delete | Delete eligible drafts or initiate permitted retained case removal/cancellation; never bypass retention |
| submissions.restore | Restore eligible removed cases under policy and record history |
| submissions.dispose | Separate controlled records disposition, subject to policy, hold checks and required approval |

Applicant access is based on verified ownership or an explicitly authorized delegate; they can view their own case, submitted data, permitted messages/files and released outputs; edit drafts, respond to correction requests and acknowledge release. They can delete their own unsubmitted draft or request withdrawal where allowed. They cannot see staff-only notes, other applicants, unpublished decisions or unrelated case files.

Staff access requires a current membership plus explicit scope and permission (assignment, service, department or authorized organization-wide responsibility). A viewer cannot process; a processor cannot approve, release, delete or reassign unless separately granted. Check action permissions at the API and in the database where applicable. Field-level projections must omit unauthorized contact data, internal notes and private identifiers. Deny unauthorized access to list counts, search, detail, nested attachments/messages, downloads, exports, notifications and commands. No case existence disclosure via inconsistent unauthorized responses; return a neutral not-found/unavailable response for unauthorized object lookups, use appropriate authentication/permission errors for other operations.

## 5. PostgreSQL / Supabase Cloud security

- Use verified Supabase Auth identity (validate access token, issuer, audience and expiry according to the chosen deployment); map it to a stable application principal. Never trust caller-supplied user IDs, organization IDs or role strings as authority.
- Version and test RLS on every exposed case/related table. Scope reads and writes by tenant and verified owner or authorized staff assignment/grant; validate both existing and proposed row values on updates. An authenticated role alone is not sufficient. Restrict API-exposed schemas/grants and use safe server-side projections. Review joins, views and functions for RLS bypass; prefer invoker rights and narrowly scoped database roles. Use privileged service credentials only on server and never as a substitute for authorization; avoid bypassing RLS for ordinary user requests.
- Keep public tracking behind a narrow rate-limited endpoint/projection; do not grant anonymous access to case tables. Return only reference, service label if safe, coarse stage/status, appropriate timestamps and applicant-safe next step. No name/contact, internal notes, staff identities, raw attachment URLs, detailed case or final file. A reference or UUID alone is not authentication.
- File upload/download authorization checks case, requirement/version, role, visibility and lifecycle. Issue short-lived scoped signed transfers to customer storage only after authorization. Verify upload integrity, size/type and scanning status before accepting official file or receipt. No public buckets for private files. Revoked access blocks new authorizations; account for signed URL expiry and provider behavior. Use separate approved endpoints and restricted network access for storage adapters.

## 6. Proposed API contract (not implemented)

Versioned endpoints are illustrative; finalize names and response schemas with frontend. All protected endpoints authenticate and derive principal from verified identity, validate tenant and action scope, and return only authorized fields.

| Method and endpoint | Purpose |
|---|---|
| GET /api/v1/me/submissions | Applicant's own permitted case list |
| GET /api/v1/me/submissions/:submissionId | Exact applicant case detail |
| POST /api/v1/organizations/:orgId/submissions | Create permitted case/draft for configured service |
| GET /api/v1/organizations/:orgId/submissions | Scoped staff queue with service/status/assignment/deadline filters, pagination and authorized group counts |
| GET /api/v1/organizations/:orgId/submissions/:submissionId | Exact scoped staff case detail |
| POST /api/v1/organizations/:orgId/submissions/:submissionId/actions | Typed allowlisted commands: submit, review, request revision, assign, approve, reject, release, acknowledge, close or withdraw, subject to role and state |
| POST /api/v1/organizations/:orgId/submissions/:submissionId/attachments/authorize | Request scoped upload authorization |
| POST /api/v1/organizations/:orgId/submissions/:submissionId/attachments/:attachmentId/download-authorization | Request authorized download/preview |
| POST /api/v1/organizations/:orgId/submissions/:submissionId/removal-requests | Retention-aware removal/cancellation request with reason |
| POST /api/v1/organizations/:orgId/submissions/:submissionId/restore | Restore eligible removed case |
| GET /api/v1/public/tracking/:trackingNumber | Minimal public projection; no private record access |

Applicant commands use the same validated domain operations via a separately scoped applicant route or shared route with strict owner permission checks. No unrestricted PATCH of arbitrary fields, tenant, owner, permissions or status. Define distinct request/response schemas, validate parameters and payloads, stable error codes, pagination, request IDs and idempotency keys. Authorization applies before data/count retrieval, not after sending results. Return only authorized group aggregates. Public tracking and authorized exact case lookup are distinct. Never place contact data or access secrets in URL query strings. Add secure notifications/deep links that still require authorization.

## 7. Submission processing and deletion

Implement explicit transition commands and stage guards, immutable active file revisions, per-requirement review, separate public messages/internal notes, and final decision/release gates. Submission and resubmission keep the same ID/reference. Use transaction plus optimistic revision check or row locks, unique idempotency constraints, audit event and task/outbox updates. Never issue successful official receipt before required verified storage references and committed case data exist. Concurrent review/delete must not race past policy.

Deletion is not equivalent to destroying government or official records:
- Owner of unsubmitted draft may delete eligible draft with confirmation; unreferenced blobs can be cleaned after reference and retention checks.
- Applicant may request withdrawal of a submitted case where allowed; staff with explicit delete/cancel permission may perform policy-approved retained removal, recording reason, actor, time, prior status and audit. Removed cases leave active queues but are preserved according to retention; active tasks and pending actions must be resolved. Keep applicable tracking outcome/history without leaking confidential information.
- Restore requires separate permission and policy review; record restoration, safely resolve workflow/assignment and preserve original IDs.
- Block ordinary destructive deletion of completed, archived, signed, official or legally held records. Permanent disposal is distinct from routine removal: authorized records officer, verified retention eligibility, hold/dependency checks, any required approvals, auditable decision, and controlled deletion of eligible storage objects. Never remove shared/referenced objects. Design durable, idempotent cleanup with retry/error handling and applicable backup-retention treatment.
- Use transactionally consistent state and history; do not rely on frontend hiding a delete button.

## 8. Architecture

```text
Applicant / staff frontend (private exact submission ID routes)
          | verified session
          v
Versioned API -> identity + tenant/case permission resolver
          |                |
          |                +--> membership/ownership/role + stage/policy
          v
Case commands and scoped queries -> PostgreSQL + RLS (Supabase Cloud)
          |                |-- requirements/files/reviews/messages
          |                |-- workflows/tasks/decisions/releases
          |                |-- removal/restore/retention/audit
          +--> approved storage authorization -> customer-owned storage
Public receipt reference -> separate minimal tracking projection
Future portable self-hosted Supabase / optional organization nodes
```

## 9. Implementation sequence and tests

1. Establish portable Supabase Cloud identity/database integration and migrations; create separate test environment, never real citizen data for development.
2. Implement stable ID/reference generation, unique constraints, case ownership and scoped grants. Verify tenant-aware relationships.
3. Implement reusable authorization resolver, RLS policies, safe projections and exact case list/detail API; validate on two organizations and two distinct applicants.
4. Implement typed intake, requirements/files and secure storage adapter flows, idempotent transactions and receipt creation.
5. Implement review, processing, assignment, applicant correction, messages, final release and tracking; synchronize tasks/audit/outbox.
6. Implement retention-aware removal/withdrawal, restore and separately controlled disposal; validate legal hold and object references.
7. Integrate frontend routes and permission-aware controls; update user/admin manual for changed behavior, run integration and security tests before enabling real use.
8. Verify migration portability and backup/restore, monitoring and incident recovery. Self-host only after rehearsal.

Acceptance tests: two applicants cannot read or change each other's cases by swapping IDs; staff in one tenant cannot read/process/delete another tenant's case or nested attachment; unauthorized ID and list/group count leakage denied; view-only cannot process; process-only cannot approve/release/delete; revoked memberships and delegates cannot obtain new downloads; invalid/duplicate transition and repeated submit are safe; stable ID/reference survive resubmit/restore; public reference never returns private data; draft delete and authorized retained removal behave differently; hold/retention and shared references prevent purge; restore retains audit/history; concurrency and failed upload/persistence do not issue receipt or silently delete data. Test real RLS with restricted identities, not only privileged clients. Record test results and blockers. No production claim until implemented and verified.

## 10. Current implementation boundary

Only backend foundation/health and pricing utilities exist. These contracts are a plan, not deployed endpoints, migrations, real permissions or a connected Supabase project. Frontend mock access is for demonstration only. Keep secrets and real applicant records out of source control and local demos.
