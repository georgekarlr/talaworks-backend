# Submission identity, authorization and lifecycle — backend implementation plan

Updated: 2026-11-29. Planned, not deployed. Align with [Ultimate Plan](https://github.com/georgekarlr/talaworks/blob/main/ULTIMATE_PLAN.md) and [Current Implementation Plan](https://github.com/georgekarlr/talaworks/blob/main/CURRENT_IMPLEMENTATION_PLAN.md). This supersedes earlier application/file versioning design.

## 1. Goals and decisions

Native TalaWorks and TalaBridge are first-class clients of one canonical submission API. Support native citizen/internal employee intake, shareable hosted forms, authenticated external website launch and API integrations. File handling is case-only: requirements, requested replacements and authorized final output uploads/previews/downloads. No standalone document library/import, office editor or active application/file versioning. Electronic Signatures is a local download-only own visual signature utility, no document stamping or signing API. Storage is optional per service: data-only, optional paid TalaWorks Storage ($10/TB/month), BYOS or verified external connector. Supabase Cloud Auth/PostgreSQL initially, portable migration to self-hosted later. The owner-selected project is accessible per latest read-only check; public schema and registered migrations were empty at that check. Reverify before any changes. Exact reference remains in private configuration. No real data or production claims until assurance.

## 2. Identity and schema

Every independent application attempt has a unique immutable submission UUID, distinct unpredictable public receipt reference, tenant, service, applicant principal, actual submitter, optional trusted integration/external application ID, source, current form data, current requirement slots, workflow, tasks, decisions and events. Draft keeps ID; issue receipt on durable submit. Requested replacement keeps identity. Explicit repeat application receives new UUID and receipt, independent processing. Idempotency retries do not create new cases.

Proposed tables (finalize after source and database inspection):
- profiles/identity mappings, organizations, memberships, roles, permissions, case/service/unit grants;
- services, published form/service configuration snapshots, requirements, workflow definitions and instances;
- submissions, current form data, requirement slots, current attachments, replacement requests, review decisions, messages/internal notes, tasks, tracking events, final decisions/outputs and acknowledgments;
- integration registrations, verified external subject mappings, launch sessions, allowed scopes/return destinations, metadata maps, webhook subscriptions/outbox/delivery attempts;
- optional storage descriptors/object references, managed-storage entitlements and capacity reservations, removal requests, retention/holds, audit, idempotency.

Do not implement attachment_versions, response revision history, submission version counters or version selectors. Configuration/API/schema releases may be versioned; official released documents remain read-only. Use transaction concurrency token or row locks for race safety, not product version history. One current attachment per slot; multi-file requirement uses independent slots. Audit minimal prior reference/checksum/actor/reason/time where required; prior bytes retained only under applicable policy as restricted records outside current attachment API. No automatic destruction or user-visible file history. Composite tenant-aware constraints/foreign keys and unique identity/reference/external idempotency scope. Preserve legacy IDs via explicit mapping if importing; never infer verified ownership from name/email or invent new cases from old version history.

## 3. Service policies and operations

Service specifies published form/field validation, audience, permitted channels, optional storage mode, requirements, workflow, output and replacement/repeat rules. Snapshot applicable policy at submission; explicit controlled changes only.

- Draft edit/delete by authorized owner; validate actual required fields and files before submitting.
- Replacement only when enabled, stage permits and scoped staff opens request for exact slot or field with reason/instructions/due date. Applicant can fulfill only permitted open request. Validate staged bytes and type, integrity, scan, ownership, reference and policy; atomically exchange current attachment pointer and reset affected review result; other accepted requirements unaffected. Same case/reference. Failures leave prior file intact. Prevent stale/double requests and shared reference cleanup. No file version record.
- Repeat policy: no repeat, after eligible terminal case only (default), or allow concurrent active cases; optional eligibility window, count, verified applicant/service/subject key. Enforce eligibility transactionally under concurrency and idempotency. A repeat opens new independent case with new ID/reference; prior unchanged, no copied attachments, approvals, tasks or decisions. Optional authorized prior-case link only. Prefill permitted metadata with consent. No automatic repeat upon revision.
- Review/assign/approve/release/complete via typed commands with stage/permission guards. Approval requires accepted required data/files and sign-offs. Attach final artifact only within authorized case release or issue decision-only outcome, acknowledgment if required. No editor or final output versioning; corrective decision/case under policy rather than overwrite.
- Withdrawal/removal/restoration and disposition separated. Retained removal requires explicit grant/reason/actor/time and audit. No ordinary destructive delete of official, completed or held case. Eligible unreferenced draft/temporary blobs may be cleaned with reference and policy checks. Permanent disposition requires separate authority/retention/holds/dependencies/approvals and durable auditable cleanup.

## 3.1 Lean workspace boundary

Keep only case-centric intake, processing, tracking and native/bridge configuration. Workflow stages, staff assignments, messages, case-linked paper custody, archival/retention and metrics are submission features, not independent workspaces. No generic document import, editing, templates, signature collection, signing workflow or separate document-management API. Every file transfer is scoped to a case, requirement/current slot or final output; data-only requires no storage. Download-only visual signature creation remains local and is not evidence of approval. Preserve existing signed records, historical data and authorized recovery/export; do not purge retired modules' data. Keep administrative membership, roles, integration, storage and licensing contracts.

## 4. Security and access

Deny by default. Verify authenticated native or trusted mapped external principal, organization, active membership or applicant ownership/delegation, role/action grant, case/service/unit/assignment scope, current stage and retention restrictions. No authority from raw ID, email, names, selected role, integration metadata, public reference or user-editable claims. Staff/admin/platform roles not automatically unrestricted. Separate view, process, assign, approve, release, request replacement, fulfill replacement, repeat intake, delete draft, withdraw, remove, restore and dispose permissions. Apply at query/command boundary including list counts, search, nested attachments, files, contact, notes, messages, outputs, notifications, exports and webhook payloads.

Supabase: validate identity issuer/audience/expiry and authoritative grants; RLS on every exposed table, appropriate grants, tenant ownership predicates, update USING/WITH CHECK, safe invoker views/functions; privileged keys server-only, no bypass as substitute for authorization. No anonymous table access. Public tracking endpoint rate-limited minimal allowlisted status/service/reference/timestamps/approved next step. No raw free text, PII, internal note, custody location, storage URL or private record. Use restricted identities for security tests. Case reference does not confer access.

## 5. Optional storage

Data-only form requires no storage descriptor and may complete with decision-only output. File-required service requires eligible approved destination. Optional files obey configured constraints. TalaWorks-managed storage, customer S3-compatible or authorized gateway, or verified external file connector. No arbitrary URL fetch, credentials in browser, implicit central fallback or automatic shared object deletion. TalaWorks Storage is a separate capacity add-on at $10/TB/month. Proposed purchased whole decimal TB, 1000 cents per TB monthly; billing terms, provider, backup and traffic coverage need approval. No charge for BYOS or data-only. Track committed/reserved bytes transactionally; enforce quota, concurrent reservations and staging during replacement. Release failed reservations; preserve authorized reads/export, legal holds and retention-safe cancellation. No silent overage charges or upgrades. No real provisioning/billing until verified. Authorize short-lived scoped upload/download; validate ownership, size, integrity, type and scanning before official receipt/replacement. Staged file commit and cleanup idempotent, no receipt on failed persistence. Preserve original signed artifacts and retention/hold rules. Backup independent from live storage/replication.

## 6. Native and TalaBridge API (proposed)

All protected routes use same permission resolver and canonical domain. Example versioned API paths under /api/v1:
- GET /me/submissions and /me/submissions/:id — authorized applicant listing/detail across tenants.
- GET /organizations/:orgId/submissions and /organizations/:orgId/submissions/:id — scoped grouped staff queue/detail.
- GET /forms/:publishedFormId — safe published form schema/access policy; private form requires authorized session.
- POST /organizations/:orgId/submissions — create permitted draft/independent application; explicit repeat eligibility.
- POST /organizations/:orgId/submissions/:id/actions — typed allowlisted submit, assign, review, approve, release, acknowledge, withdraw, close commands; no arbitrary PATCH.
- POST /organizations/:orgId/submissions/:id/replacement-requests — scoped request for slots/fields.
- POST /organizations/:orgId/submissions/:id/replacement-requests/:requestId/fulfill — scoped current-file/metadata replacement.
- POST /organizations/:orgId/submissions/:id/attachments/authorize and /attachments/:attachmentId/download-authorization — approved transfers.
- POST /organizations/:orgId/submissions/:id/removal-requests and /restore — audited retained removal/restore.
- GET /public/tracking/:reference — minimal public status.
- POST /bridge/sessions — authenticated integration server requests scoped launch.
- POST /bridge/exchange — exchange one-time opaque code for scoped session; approved redirect/return.

Applicant actions use equivalent owner-scoped routes or shared commands with strict owner checks. Validate payload and route IDs, tenant, eligibility, action, stage, idempotency and concurrency. Query authorized rows before counts/projections. Never expose secrets/contact in URLs.

## 7. Bridge design

Hosted form share links work without external website integration, with explicit audience controls; guest case access requires verified claim/authorized session rather than tracking reference. Existing website can render own form or open hosted form in ordinary tab/redirect. Register connector per tenant, allowed services/actions/audiences, verified identity issuer/subject mapping, allowlisted origins/exact callback destinations, typed metadata mapping, server-only credentials, status/revocation and safe logs. Prefer OIDC where suitable; custom server-to-server handoff with short-lived single-use opaque codes, replay protection, scoped session, redirect validation and validated prefill. Never trust external role/ownership assertions without verified configured trust/grants. No browser automation, privileged arbitrary plugin code or direct external database access. API and native clients share case engine. Signed webhooks with minimal permitted event payload, idempotent retries, timestamp/replay validation, callback network restrictions, revocation and audit. Verify current provider/security docs before implementation.

## 8. Architecture

```text
Native citizen/staff  |  Hosted forms  |  External websites/API
                      v
              Unified authenticated API / bridge
                      |
              Identity + tenant + scoped actions
                      |
          Forms + submissions + current attachment slots
          Replacement requests | independent repeat cases
                      |
             Supabase Cloud Auth/PostgreSQL/RLS
                |                 |
          Audit/workflow      Optional approved storage
          tracking/outbox     managed storage/S3/gateway/external connector
```

## 9. Implementation and verification

1. Inspect selected project and migration history, current frontend types; create local/test schema migrations and verify before applying to cloud. Keep exact endpoint in private environment. No real records.
2. Implement identities, service/form policy, case IDs, membership, RLS and action grants; scoped list/detail and data-only submission API first.
3. Add optional storage, current attachment slots, requested replacement and separate repeat intake, transactional eligibility/idempotency, workflow/review/decision/communication/release.
4. Implement hosted forms, native integration, trusted bridge session exchange, mapping and callbacks; then API/connector and signed webhooks.
5. Test applicant A cannot view/process B; cross-tenant and nested attachment denial; view-only cannot mutate; scoped staff, role revocation, safe public projection, metadata-only with no storage, blocked required file without storage, correct optional capacity pricing, scoped quota and simultaneous reservation enforcement, request replacement same ID and no version history, failure leaves prior current file, new independent repeat ID only when policy permits, concurrent attempts/retries, no premature receipt, retained removal/hold/restore, legacy no destructive split/purge, bridge replay/redirect/spoofing/revocation/webhook tests. Test RLS with unprivileged identities and actual integration, not merely service-role clients.
6. Integrate frontend, update manual only changed behavior, record test/build/backup/restore evidence, pilot and verify security; self-hosted migration rehearsed later.

Foundation only at present. No deployed case APIs, schema/RLS, real bridge sessions or storage adapters. Documentation changes do not initialize Supabase.
