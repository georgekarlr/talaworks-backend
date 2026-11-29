# Submission Groups, identity, authorization and lifecycle — backend plan

Updated: 2026-11-30. Planned, not deployed. Align with [Ultimate Plan](https://github.com/georgekarlr/talaworks/blob/main/ULTIMATE_PLAN.md) and [Current Implementation Plan](https://github.com/georgekarlr/talaworks/blob/main/CURRENT_IMPLEMENTATION_PLAN.md). Supersedes independent-group and guest-intake assumptions while retaining no services or versioning.

## 1. Goals and decisions

Canonical authenticated principal across Tala native and linked verified organization accounts. No guests, no Submitter staff role. Organizations lightweight group container/staff context, not required for citizens, no service hierarchy. One account can own applications and be staff across multiple organizations. External-only authentication supported without a second native registration. Native and TalaBridge share case engine; optional metadata, file-only, generic optional approval files, no application/file versions or standalone import/editor/signing. Local own signature PNG utility. Storage $10/TB/month optional, BYOS or connector; metadata-only no storage when no outputs. Supabase Cloud Auth/Postgres initially; selected project previously checked healthy/public tables/migrations empty, recheck before work, exact ref private. Portable self-host later. No production data until verified.

## 2. Proposed schema and identity

- principals (canonical stable UUID, profile, state); auth_identities (native/external provider kind, issuer, verified subject, provider/integration trust namespace, principal FK, verifiedAt/status), unique provider subject namespace; verified linking transactions, recovery and audit;
- organizations (ID, name, owner, state), organization_memberships (principal, org, status, admin grants), invitations, ownership transfers;
- submission_groups (group ID, organization ID), group_members and explicit group/action grants, optional case assignment scope; applicant eligibility independent of staff; group auth provider policy, intake/metadata/slots/processing snapshots;
- submissions (immutable UUID, org/group, applicant principal, submitter principal, channel, optional external ref, status, current metadata), current files/slots, replacement requests, decisions, messages/notes/events, generic approval outputs and acknowledgments;
- organization integration/provider registrations and explicit group/action grants, identity mapping, launch sessions, webhooks/outbox/delivery;
- billing accounts/allocations/subscriptions/storage entitlements/reservations/destinations/object refs, billing history, audit/retention/holds/removal/idempotency/legacy mappings.

Composite org/group foreign keys and case-scoped children, immutable owner/group IDs; no serviceId or file/submission version counters. One current file/slot. Unique unpredictable public receipt after durable submit; draft/replacement same ID, repeat new case; retries idempotent. Canonical principal independent of email, organization or provider. No automatic account merge by email/name/external numeric ID, no guest principal for new cases.

## 3. Identity, linking, organization membership and access

Tala authentication via Supabase Auth initially. External provider trusted configuration per organization, verified issuer/audience/expiry/subject and appropriate authentication flow; external-only user mapped to canonical principal without native password. Existing principal links another external identity only with authenticated session, fresh external proof, explicit consent, uniqueness/transaction checks and audited state; if already bound to different principal require fresh proof of both and controlled collision/recovery, no auto merge or ownership reassignment. Same email allowed across distinct provider identities; no account enumeration. Unlink requires reauthentication and at least one other usable sign-in method, audit and revocation; no case deletion. Recovery using native/provider verified sign-in, optional linked native continuity; external-only uses provider recovery. Revoked provider/session stops access via that credential; revoke applicable staff grants; owned cases remain tied to verified principal subject to lawful retention/policy, not automatic transfer. Do not expose linked identities across organizations. Verify actual Supabase/provider capabilities and current security docs before implementation.

Group auth policy native Tala, approved external provider(s), or both. Public group link shows safe intake info only until sign-in, no anonymous draft/upload/submit or guest access. Restricted applicant eligibility separate from org/group staff membership. Authenticated own-case access and global My Submissions recover forgotten references after login; public reference not authentication. Minimal status-only public lookup optional compatibility, not private access/recovery.

Organization owner invites verified principal, assigns one or multiple groups and per-group roles Owner/Manager/Processor/Approver/Viewer/custom. No Submitter preset. Active org membership AND explicit group/action grant plus case scope/state for staff. Owner has explicit admin grant, not universal case read (proposed explicit owner view on group creation); delegated manager cannot grant beyond authority. Membership accepted before access, pending no grants, group revocation affects group, org revocation invalidates all org staff access. Last owner protected, ownership/payer transfer accepted/audited. Applicant owns own cases regardless of staff membership; staff can be applicant on same account; optional conflict rule. Payer, selected org, email or linked account alone no authority. Group create under authorized organization; minimal org registration only for operators, no service/sector. Pause intake not existing processing. Group/organization archive no cascade deletion.

Deny default, verify native/mapped session and principal server-side, active membership, grant/action, org/group/case scope, lifecycle/retention. No client-supplied actor/role/ownership or unrestricted patch. Scope all queries incl counts/search, nested files, notes, outputs, exports, integrations and notifications. Role-safe projections, no raw case to applicant or unscoped legacy bundle. RLS on all exposed tables, least privilege grants, invoker views/functions, update USING/WITH CHECK; privileged credentials server-only. Public tracking predefined safe event/status only, no arbitrary event note, PII, storage link or physical location; rate limit. Staff selected organization scopes cache and API; global owned cases unaffected. Revocation denies new storage URLs; short-lived transfers. Test with restricted real identities.

## 4. Processing, replacement and repeat

Group settings optional file slot/cardinality/type/size constraints, optional metadata/conditions, audience/channel, simple stages/assignment/deadline, output, repeat/replacement and storage policies. Snapshot applicable published rules, no silent expansion. Draft editable only by authorized owner. Validate meaningful data/file requirement and durable storage before receipt. Default simple Received -> Review -> Decision -> Completed, optional release/acknowledgment. Separate typed actions and permissions; no generic PATCH. Review required files/data before approval, final output attached only to authorized case release or decision-only result. Read-only released artifacts, corrective case/decision under policy; no document editor, general uploads, signature API. Messages, assignment/custody, archive, audit, retention and safe metrics live within case/group; no broad workspace.

Replacement enabled by group and stage, processor opens request exact slot/field with reason/instructions/due date. Applicant may fulfill only authorized targets. Validate staged new file, ownership, checksum, scan, type, quota; lock case/slot/request and atomically exchange current file ref, reset affected acceptance, preserve unrelated decisions, same UUID/reference. Failed swap leaves prior current file; retry safe, stale/double requests denied. Record minimal prior reference/checksum/decision and actor/reason/time where required, not product file versions. Prior bytes only retained under policy in restricted records; no automatic purge or shared-ref deletion. Block/escalate when hold forbids exchange.

Repeat separately allowed: none, after eligible closure (proposed default), concurrent active cases; optional eligibility period/count/verified subject key. Transactional eligibility locks and idempotency keyed to principal/group; independent new ID/reference, no inherited files/approval/notes/tasks; explicit permitted metadata prefill and optional informational link. Retry is not repeat. Withdrawal/retained removal/restore/disposal distinct authorized commands with reasons/audit; eligible draft cleanup after references/holds; no destructive ordinary delete of submitted/official cases. Group/case removal never automatically purges storage. Permanent disposition controlled under policy, approvals, audit, cleanup retries and recovery.

### 4.1 Optional approval-file release

Group policy approval_output_mode = status_only (default), optional_files, required_files; configurable min/max count where applicable. Store generic output file records in final_outputs or related output_files with group/case ownership, unique file ID, descriptive label, MIME, size/checksum, storage reference, uploader and releasedAt/releasedBy. No fixed permit/certificate/receipt type requirement; these are examples of externally prepared files. No document generation, templates, signing, generic import or versions. Separate applicant input slots from staff outputs. Stage output bytes privately; only authorized release can expose them to applicant. Approve and release permissions remain independent; combined command requires both. Required files gate completion; approved awaiting release is distinct from released, and optional acknowledgment may gate completion. Status-only and zero-file optional approval need no storage. If attaching files to metadata-only intake, validate eligible output storage, group/case scope, quota/reservation, type/size/integrity/scan and durable commit before release. Failure preserves decision and no false completion; retry idempotent. Read-only released files, corrective case/decision under policy; no overwrite/versioning. Applicant gets authorized scoped preview/download only for own released files; public tracking no file access, webhooks minimal and authorized references only. Audit release actor/time and file refs. Test optional zero/multiple, required count, distinct approval/release grant, cross-group, unreleased access, capacity/failure, immutable output and applicant download.

## 5. Optional storage and billing

Data-only group with no file output needs no file destination; input/output file-enabled requires eligible explicitly selected managed/BYOS/verified connector before receipt. Proposed whole decimal TB purchased at 1000 cents/TB/month; minimum, proration, annual/traffic/backup terms need approval. $10 rate specified. Managed provider selected: Backblaze B2. Separate entitlements from descriptors and case permissions. Billing account can sponsor multiple explicitly allocated groups, one active allocation per paid group; no payer content access. Organization tier (restore label; preserve legacy Group contracts), base $29 including one member + $1/additional unique eligible active internal member (provisional), Personal free eligibility/limits undecided, Custom negotiated. Count distinct eligible internal members across allocated groups once, including owner and retained-access leave, exclude invited/former and submit-only/public applicants. Unrelated paying accounts separate. Preserve legacy agreements/invoices, no automatic charge. Price safe integer cents = base+additional members+1000*managed TB+other approved add-ons. BYOS/data-only no capacity charge. No double-billing or per-group base fee within one account.

Scoped storage destination ownership and allocation; shared managed capacity only among authorized allocated groups. Reserve committed+pending bytes transactionally, protect concurrent limits and replacement staging, release failed reservations, authorize short-lived uploads/downloads with group/case/slot/output scope and actual file validation before receipt. No generic document upload or arbitrary URL fetch, no silent overage/upgrade/fallback. At capacity preserve reads/export, block or queue writes, explicit expansion. No destructive cancellation; retention/hold and grace/export policy. Independent backup and restore. Cost validation includes wholesale/traffic/requests/backup/support/payment/operations; at all-in cost above $10/TB storage loses money. No actual provision/billing until verified.

Managed provider selected: Backblaze B2 private S3-compatible adapter, see [implementation and migration plan](backblaze-hetzner.md). Existing BYOS/connector and metadata-only choices unchanged. Validate actual bytes and version-specific disposition; no public bucket or browser application keys.

### 5.1 Retention, disposal and separate database capacity

Add organization minimum/group retention policies, separate input/output/record eligibility, review and scheduled disposal date, retain-all default, authorized file-only vs full-record disposal. Protect holds, active cases, required records and shared references; review/revoke external visibility, grace/cancel/extend, idempotent verified cleanup and minimal audit. Keep retained case decision and unavailable file marker; full disposal requires separate review. Independent database logical GB entitlement/usage/reservation, separate from managed file TB and actual shared provider disk. Explicit upgrade, no surprise charge or auto-purge. See [retention and capacity](retention-capacity.md) for schema, API, state machine, metering, tests and pricing assumptions.

## 6. Proposed native and TalaBridge API

Use /api/v1 with versioned contracts; exact names subject to implementation review.
- GET /me/organizations — active verified staff memberships; POST /organizations — eligible owner creates minimal organization.
- POST /organizations/:orgId/member-actions — invite/accept/assign explicit group grants/revoke/transfer under owner or delegated grant.
- GET /me/identities, POST /me/identity-link-sessions and /me/identity-link-actions — scoped link/exchange/unlink with fresh proof and replay/last-method checks.
- GET/POST /organizations/:orgId/groups — selected organization authorized listing / create group.
- GET /groups/:groupId (resolve and verify parent organization), explicit settings and member/invitation actions — group grants and owner transfer.
- GET /groups/:groupId/intake — safe public instructions; authenticated allowed method required before draft/upload/submission; private requires explicit eligibility.
- GET /groups/:groupId/submissions — authorized received queue.
- POST /groups/:groupId/submissions — create eligible draft/independent application.
- GET /groups/:groupId/submissions/:submissionId — authorized exact case, role-specific projection.
- GET /me/submissions — global verified owned cases; GET /organizations/:orgId/received — scoped staff cases across authorized groups.
- POST /groups/:groupId/submissions/:submissionId/actions — allowlisted submit, assign, review, approve/reject, release, acknowledge, withdraw, close; explicit grant/state check.
- POST /groups/:groupId/submissions/:submissionId/replacement-requests and /replacement-requests/:requestId/fulfill — target slots/fields.
- POST /groups/:groupId/submissions/:submissionId/attachments/authorize and /attachments/:attachmentId/download-authorization — exact scoped transfers.
- POST /groups/:groupId/submissions/:submissionId/approval-files/authorize and /approval-files/:fileId/download-authorization — scoped staff output upload and released applicant download; release via typed action, not upload alone.
- POST /groups/:groupId/submissions/:submissionId/removal-requests and /restore — policy/audit.
- GET /public/tracking/:reference — safe minimal status.
- POST /bridge/sessions and /bridge/exchange — scoped authorized launch and single-use exchange.
- Billing account pricing/entitlement endpoints scoped separately; no data privilege from payment.

Validate all payloads/route IDs/group grants, state, repeat/replacement policy, idempotency and transactions. No service endpoint required; organization and group scope both checked; legacy lookup only maps exact authorized case. No unrestricted list/update, no direct external DB credentials.

### 6.1 User-linked files

Add GET /me/files, GET /me/files/:fileId, GET /me/submissions/:submissionId/files and POST /me/files/:fileId/download-authorization, plus scoped staff case-file list/download. Caller principal derived from verified session; external user delegation limited to integration's organization and granted groups, not all linked organizations. Current eligible submitted attachments and released approval files only; no private stages, replaced versions or generic file library. Safe metadata and per-request short-lived transfer authorization. See [user-linked files API](user-files-api.md) for detailed contracts, schema/authorization, storage handling and verification. Implement native read/download first, then scoped external delegation; no arbitrary user ID/email access.

### 6.2 Controlled file sharing and public publications

Private file access is unchanged. Support explicit restricted recipient/organization grants, expiring revocable share links and deliberate public publications (including optional org-scoped public profile alias listing only approved files). Anonymous visitors can view only authorized published/link files, never submit or access other user records. Separate publication/sharing permissions and disclosure policy; default private, no automatic publication on approval. No public user lookup by email, canonical ID, external ID or tracking reference, no permanent origin URL. See [file sharing/publication plan](file-sharing-publication.md) for proposed API, schema, scope, revocation and tests. Build after private file authorization; no real public file exposure until security/disclosure testing.

## 7. Bridge design

Hosted group upload link (optional metadata fields) can exist without integration. External website retains own auth/forms; connector and provider registration scoped to organization plus explicit allowed groups/action/audience, verified external subject mapping, exact return/callback/origin, typed metadata mapping, server-only secret, revocation and sanitized logs. Prefer OIDC where suitable; custom authenticated server-to-server launch short-lived one-use opaque code, replay protection, group/audience/session scope, approved redirect, normal browser tab (no automation). External role/ownership ID not proof; verified provider and canonical mapping plus org membership/group grants required for staff. Link identities only via fresh proof; no guest or email merge. API uses same group engine. No PII/secrets in URLs, arbitrary privileged plugin or fetching untrusted destinations. Webhooks signed, minimal scoped events, retries/deduplication, timestamp/replay checks, network restrictions, revocation/audit. Verify current provider/security docs before implementing actual integration.

## 8. Architecture

```text
Native Tala sign-in | trusted organization sign-in
                    |
             canonical linked principal
                 |                   |
        global owned cases      selected organization staff
                               active org + group grant
                 +--- unified submission API ---+
                     |                          |
           Supabase Auth/Postgres/RLS     billing entitlement
              audit/outbox + optional scoped storage
                      managed $10/TB / BYOS / connector
```

## 9. Migration, implementation and verification

Recheck selected Supabase project and migrations; do not import fictional demo data. If importing real legacy data later, preserve group/case IDs, refs, blobs, released outputs, records/holds, precise memberships and subscriptions. Restore org from reliable legacyOrigin, no merge by name/email/payer alone; unmapped groups private owner-controlled separate org by proposed default, ambiguous ownership locked for review. Derive org memberships only from verified group grants, no broadened case access. Remove Submitter, preserve separate eligible applicant access, unknown legacy guest ownership controlled review only, no new guests. No auto-link by email or case transfer; old contracts preserved. Idempotent migrations, restricted legacy recovery.

1. Local/test SQL migrations for canonical identities/org/members/groups/grants/cases/billing, RLS; inspect and review before cloud.
2. Native auth/recovery and owner group assignment, scoped selected-org reads, global owned cases, authenticated intake. Tests: citizen no staff role, same email not auto merge, cross-org/group denial, group revoke vs org revoke, last owner, payer not authorization, no guest/private reference access.
3. Current files/replacement/repeat, generic approval file policy, separate release, quota/retention/audit; durable receipt and idempotency, safe tracking and legacy export.
4. Verified external auth/bridge link/exchange/unlink/recovery, hosted login, scoped API/webhooks. Test same-email multi-provider linking with proof, collision, provider revocation, replay/redirect, last method, no cross-org exposure, external-only sign-in, owned cases without ID, scoped processor actions.
5. Frontend integration, role/navigation tests, billing dedup/optional capacity, test/build/backup/restore, manual only changed behavior. Provider/security/cost validation before paid launch. Self-host later.

Foundation only, no deployed case APIs, group schema/RLS, real bridge or storage adapters. Documentation does not mutate Supabase.
