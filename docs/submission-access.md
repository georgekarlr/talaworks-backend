# Submission Groups, identity, authorization and lifecycle — backend plan

Updated: 2026-11-29. Planned, not deployed. Align with [Ultimate Plan](https://github.com/georgekarlr/talaworks/blob/main/ULTIMATE_PLAN.md) and [Current Implementation Plan](https://github.com/georgekarlr/talaworks/blob/main/CURRENT_IMPLEMENTATION_PLAN.md). Replaces organization/service-centric and versioned-case architecture.

## 1. Goals and decisions

One canonical group-scoped submission engine serves native accounts, group share links, trusted external identity and TalaBridge APIs. No mandatory organization, service, department, standalone form or document library. Group is independent ownership/access scope; optional metadata and processing stages, file-first default, metadata-only allowed. Electronic Signatures local own visual PNG download only, no signing API. Case-only file intake, requested replacement, final release. No application/file versioning. Optional managed storage US$10/TB/month or BYOS/approved connector; data-only needs no storage. Supabase Cloud Auth/Postgres initially, portable self-hosted migration later. Selected project accessible and empty public table/migration list at previous read-only check; reverify before work. Exact reference in private configuration. No production or real data until tested.

## 2. Proposed schema and identity

Finalize SQL after inspecting project/source; proposed tables:
- profiles, external_identity_mappings (trusted issuer/integration/subject to verified principal);
- submission_groups (immutable UUID, owner, name, state), group_members (active/invited/revoked), role presets, group_permissions, optional case assignment grants, ownership transfer requests;
- group_settings/published intake policy snapshots, optional metadata field definitions and requirement slots, optional processing stages;
- submissions (immutable UUID, group ID, verified applicant/submitter, channel, external reference, status, assignment, due dates, current metadata, decision); current submission_files/slots (one current file per slot); replacement_requests, review_decisions, messages, internal_notes, submission_events, final_outputs, acknowledgments;
- group-scoped integration registrations and explicit connector group/action grants, launch sessions, webhook subscriptions/outbox/delivery attempts;
- billing_accounts, billing_allocations, subscriptions, storage_entitlements/reservations, storage_destinations/object references, immutable billing history; private payment boundary separate from group rights;
- audit_logs, removal_requests, retention/holds, disposal approvals, idempotency_records, legacy ID maps.

No required organizationId/serviceId, no attachment_versions, response revision history or submission version counters. Configuration/API/schema versions and internal concurrency token allowed, not file/case versioning. Group ID and case ID immutable; public receipt unpredictable unique, issued after durable first submit. Draft retains ID; authorized replacement retains ID; explicit repeat independent new case/reference. Scoped unique external reference/idempotency key; repeated retries do not create duplicate cases. Tenant/group-aware composite foreign keys and indexes enforce group consistency for child records, storage and grants. Billing account is not a tenant-wide content role. Optional old identifiers only in migration/legacy lookup, not mandatory hierarchy. Do not guess applicant ownership or fabricate repeat cases.

## 3. Group creation, grants and isolation

Authenticated person creates private named group; name only mandatory user field. In transaction create group and explicit owner grant; billing entitlement enforced separately (free eligibility/limits unresolved). Group members can be invited, accept, revoked; active authorized identities only. Owner/Manager/Processor/Approver/Viewer/Submitter are proposed grant presets, not automatic privileges. Separate manageSettings, manageMembers, view, process, assign, approve, release, requestReplacement, fulfill, repeat intake, draft delete, withdraw, remove, restore, dispose, manageIntegration and storage/payer actions. Group owner grant explicit; preserve last owner, accepted/audited owner and payer transfer; no payer/platform bypass. Same principal may participate differently across groups. Applicants submit without staff membership; verified ownership/delegation gates own case reads and actions. Optional case assignment restrictions. Public intake never reveals queue or member roster. Multiple enabled channels permitted; guest verified claim/scoped session for private followup. Paused intake still permits eligible processing, replacement, export. Archive/delete group separately with case/retention/hold checks, no cascading loss.

Verify JWT issuer/audience/expiry or trusted external mapped session, authoritative group memberships and explicit action grant, applicant ownership, case group/state, current policy and retention restrictions. Ignore self-asserted owner/group/role, name/email, IDs, subscription role, tracking reference. Deny by default, neutral unavailable errors. Scope all queries before counts/search/pagination; applicant/public safe projections, no internal notes/contacts/files/custody by public tracking. RLS on all exposed tables; appropriate grants, update USING/WITH CHECK, invoker views/functions, least privilege. Privileged credentials server only, no bypass as substitute for checks; tests with real restricted identities. Public tracking minimal allowlisted status/reference, safe label if published, timestamps/approved next step, rate limits; no raw free text or private downloads. Revoke future download authorizations promptly, short-lived transfer URLs.

## 4. Processing, replacement and repeat

Group settings optional file slot/cardinality/type/size constraints, optional metadata/conditions, audience/channel, simple stages/assignment/deadline, output, repeat/replacement and storage policies. Snapshot applicable published rules, no silent expansion. Draft editable only by authorized owner. Validate meaningful data/file requirement and durable storage before receipt. Default simple Received -> Review -> Decision -> Completed, optional release/acknowledgment. Separate typed actions and permissions; no generic PATCH. Review required files/data before approval, final output attached only to authorized case release or decision-only result. Read-only released artifacts, corrective case/decision under policy; no document editor, general uploads, signature API. Messages, assignment/custody, archive, audit, retention and safe metrics live within case/group; no broad workspace.

Replacement enabled by group and stage, processor opens request exact slot/field with reason/instructions/due date. Applicant may fulfill only authorized targets. Validate staged new file, ownership, checksum, scan, type, quota; lock case/slot/request and atomically exchange current file ref, reset affected acceptance, preserve unrelated decisions, same UUID/reference. Failed swap leaves prior current file; retry safe, stale/double requests denied. Record minimal prior reference/checksum/decision and actor/reason/time where required, not product file versions. Prior bytes only retained under policy in restricted records; no automatic purge or shared-ref deletion. Block/escalate when hold forbids exchange.

Repeat separately allowed: none, after eligible closure (proposed default), concurrent active cases; optional eligibility period/count/verified subject key. Transactional eligibility locks and idempotency keyed to principal/group; independent new ID/reference, no inherited files/approval/notes/tasks; explicit permitted metadata prefill and optional informational link. Retry is not repeat. Withdrawal/retained removal/restore/disposal distinct authorized commands with reasons/audit; eligible draft cleanup after references/holds; no destructive ordinary delete of submitted/official cases. Group/case removal never automatically purges storage. Permanent disposition controlled under policy, approvals, audit, cleanup retries and recovery.

### 4.1 Optional approval-file release

Group policy approval_output_mode = status_only (default), optional_files, required_files; configurable min/max count where applicable. Store generic output file records in final_outputs or related output_files with group/case ownership, unique file ID, descriptive label, MIME, size/checksum, storage reference, uploader and releasedAt/releasedBy. No fixed permit/certificate/receipt type requirement; these are examples of externally prepared files. No document generation, templates, signing, generic import or versions. Separate applicant input slots from staff outputs. Stage output bytes privately; only authorized release can expose them to applicant. Approve and release permissions remain independent; combined command requires both. Required files gate completion; approved awaiting release is distinct from released, and optional acknowledgment may gate completion. Status-only and zero-file optional approval need no storage. If attaching files to metadata-only intake, validate eligible output storage, group/case scope, quota/reservation, type/size/integrity/scan and durable commit before release. Failure preserves decision and no false completion; retry idempotent. Read-only released files, corrective case/decision under policy; no overwrite/versioning. Applicant gets authorized scoped preview/download only for own released files; public tracking no file access, webhooks minimal and authorized references only. Audit release actor/time and file refs. Test optional zero/multiple, required count, distinct approval/release grant, cross-group, unreleased access, capacity/failure, immutable output and applicant download.

## 5. Optional storage and billing

Data-only group with no file output needs no file destination; input/output file-enabled requires eligible explicitly selected managed/BYOS/verified connector before receipt. Proposed whole decimal TB purchased at 1000 cents/TB/month; minimum, proration, annual/traffic/backup terms need approval. $10 rate specified. Managed provider not selected. Separate entitlements from descriptors and case permissions. Billing account can sponsor multiple explicitly allocated groups, one active allocation per paid group; no payer content access. Group tier proposed rename of Organization, base $29 including one member + $1/additional unique eligible active internal member (provisional), Personal free eligibility/limits undecided, Custom negotiated. Count distinct eligible internal members across allocated groups once, including owner and retained-access leave, exclude invited/former and submit-only/public applicants. Unrelated paying accounts separate. Preserve legacy agreements/invoices, no automatic charge. Price safe integer cents = base+additional members+1000*managed TB+other approved add-ons. BYOS/data-only no capacity charge. No double-billing or per-group base fee within one account.

Scoped storage destination ownership and allocation; shared managed capacity only among authorized allocated groups. Reserve committed+pending bytes transactionally, protect concurrent limits and replacement staging, release failed reservations, authorize short-lived uploads/downloads with group/case/slot/output scope and actual file validation before receipt. No generic document upload or arbitrary URL fetch, no silent overage/upgrade/fallback. At capacity preserve reads/export, block or queue writes, explicit expansion. No destructive cancellation; retention/hold and grace/export policy. Independent backup and restore. Cost validation includes wholesale/traffic/requests/backup/support/payment/operations; at all-in cost above $10/TB storage loses money. No actual provision/billing until verified.

## 6. Proposed native and TalaBridge API

Use /api/v1 with versioned contracts; exact names subject to implementation review.
- GET/POST /groups — authorized group listing / create group.
- GET /groups/:groupId, explicit settings and member/invitation actions — group grants and owner transfer.
- GET /groups/:groupId/intake — published safe intake definition; private requires session.
- GET /groups/:groupId/submissions — authorized received queue.
- POST /groups/:groupId/submissions — create eligible draft/independent application.
- GET /groups/:groupId/submissions/:submissionId — authorized exact case, role-specific projection.
- GET /me/submissions, /me/received — owned/authorized cross-group lists.
- POST /groups/:groupId/submissions/:submissionId/actions — allowlisted submit, assign, review, approve/reject, release, acknowledge, withdraw, close; explicit grant/state check.
- POST /groups/:groupId/submissions/:submissionId/replacement-requests and /replacement-requests/:requestId/fulfill — target slots/fields.
- POST /groups/:groupId/submissions/:submissionId/attachments/authorize and /attachments/:attachmentId/download-authorization — exact scoped transfers.
- POST /groups/:groupId/submissions/:submissionId/approval-files/authorize and /approval-files/:fileId/download-authorization — scoped staff output upload and released applicant download; release via typed action, not upload alone.
- POST /groups/:groupId/submissions/:submissionId/removal-requests and /restore — policy/audit.
- GET /public/tracking/:reference — safe minimal status.
- POST /bridge/sessions and /bridge/exchange — scoped authorized launch and single-use exchange.
- Billing account pricing/entitlement endpoints scoped separately; no data privilege from payment.

Validate all payloads/route IDs/group grants, state, repeat/replacement policy, idempotency and transactions. No organization/service endpoint required; legacy lookup only maps exact authorized case. No unrestricted list/update, no direct external DB credentials.

## 7. Bridge design

Hosted group upload link (optional metadata fields) can exist without integration. External website retains own auth/forms; connector registration explicit allowed groups/action/audience, verified external subject mapping, exact return/callback/origin, typed metadata mapping, server-only secret, revocation and sanitized logs. Prefer OIDC where suitable; custom authenticated server-to-server launch short-lived one-use opaque code, replay protection, group/audience/session scope, approved redirect, normal browser tab (no automation). External role/ownership ID not proof; verified mapping and grants required. API uses same group engine. No PII/secrets in URLs, arbitrary privileged plugin or fetching untrusted destinations. Webhooks signed, minimal scoped events, retries/deduplication, timestamp/replay checks, network restrictions, revocation/audit. Verify current provider/security docs before implementing actual integration.

## 8. Architecture

```text
Native users / group share links | External website / API
                     v
            Unified authenticated API / TalaBridge
                     |
            verified principal + group/action grants
                |                       |
       group intake rules             submission state/current slots
                +-----------------------+
                     |
              Supabase Cloud Auth/PostgreSQL/RLS
               |                       |
         audit/outbox           optional managed storage / BYOS / connector
               |
        billing account + group allocation (no content privilege)
```

## 9. Migration, implementation and verification

Previous live project public tables/migrations empty; recheck, do not assume. Develop test migrations and scoped policies; do not import fictional demo records. For real legacy import if later authorized: stable old org/service maps to group, unmapped cases private Legacy/Uncategorized per old org; same names not merged. Preserve exact IDs/reference and legacy links, verify prior scoped grants before conversion, lock ambiguous ownership/access, no copying all members to every group. Preserve billing agreements, map old subscriptions to separate payer accounts/explicit allocations, preserve data/files/records/signed originals/holds and reliable active attachment pointer; historical versions restricted recovery only, never split into invented cases or purge. Idempotent transactional mapping and review, no broad access.

1. Inspect selected project/current source; local/test SQL migrations for groups, principals, memberships/grants, case/slot tables, policy and billing allocation/RLS; review and apply only after test.
2. Native create/join, authorized group/own lists, exact case, data-only and file-intake API, durable receipt. Test group A vs B even same payer, public intake not queue, owner/last owner/revocation and view-only action denied.
3. Current file slots, optional storage authorization, quota reservation, replacement/repeat concurrency, processing/release/retention/audit. Test same ID replacement, failed swap preserves file, separate repeat ID, duplicate retries, disabled policies, no version history, safe cleanup/restore/hold.
4. Hosted links and trusted group-scoped bridge exchange, metadata mapping, API/webhooks; test spoofing, replay, redirect, revocation, duplicate deliveries and group-scope.
5. Frontend integration, pricing dedup/capacity, legacy migration, tests with restricted identities, backup/restore and operational readiness. Manual update only for changed behavior. Provider/security/economics before paid storage launch. Portable self-host migration rehearsed later.

Foundation only, no deployed case APIs, group schema/RLS, real bridge or storage adapters. Documentation does not mutate Supabase.
