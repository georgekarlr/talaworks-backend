# Retention, scheduled disposal and capacity upgrades — backend plan

Updated: 2026-11-30. Proposed design, not deployed. Extends [architecture](architecture.md), [submission access](submission-access.md), [user files](user-files-api.md) and [file sharing](file-sharing-publication.md).

## 1. Goals and decisions

Allow organizations to define lawful retention, review old eligible records, schedule disposal and reclaim capacity without losing necessary application history. File bytes and database metadata are separate resources. Preserve all data by default; neither age, subscription expiry, archive status nor quota pressure authorizes destruction. No new standalone document manager or guest submissions. Retention settings belong to existing groups and organization administration, capacity settings to Settings & Billing. No mandatory automatic deletion. No live database or storage changes in this plan.

## 2. Retention policies and disposal decisions

Organization baseline policy is a minimum/upper-bound combination of applicable record classification, retention minimum, authorized disposal mode, privacy and legal constraints. Group may choose stricter rules; separate submitted attachment, released approval output and submission-record retention. Duration from eligible final closure/terminal date, indefinite/manual review, or explicit approved disposal date. Do not calculate eligibility from upload date alone. If law/policy requires longer retention, hold or review, apply protection; no universal retention term prescribed. Legal and privacy review per jurisdiction and record class. No blanket compliance claim.

| Decision | File bytes | Submission database record |
|---|---|---|
| Retain record and files (default) | Retained | Retained |
| Dispose eligible files only | Delete approved specific objects after review | Retain authorized minimal reference/status/decision/history and unavailable-file marker |
| Dispose eligible record and files | Delete all eligible, unreferenced objects | Remove/anonymize case data per approved policy; minimal legally required audit evidence only |

Archive/soft delete is not physical space recovery. Full record disposal distinct from draft removal, withdrawal, rejection, closure, hidden record, or file replacement. Retain original decision and ID/reference in file-only disposal; no automatic rejection, new version or invented case. File unavailable to download after effective disposal; native and external queries reflect status; fully disposed records absent from normal lists. Minimal audit/tombstone only where required, no complete personal data or file copies disguised as audit.

Policy version/effective date and snapshots; existing cases retain by default, retroactive changes require preview of impact, authorization and legal checks; never apply newly shortened policy silently. Store UTC, display organization timezone and exact date; distinguish eligibility date, review date, planned execution date, completed date. Schedule may be extended or cancelled before irreversible commit. Default manual review; optional automated scheduled execution only after explicit approval of policy and safeguards. Proposed 30-day notice/grace (not legal requirement), configurable longer where necessary; notify authorized staff and affected applicant where appropriate, show reason, deadline and correction/contact route. No permanent deletion solely at expiry. Require distinct grants configureRetention, reviewDisposal, approveFileDisposal, approveRecordDisposal, cancel/extend, and explicit organization/group scope; separation of requester/approver where policy requires. Billing payer cannot authorize deletion by paying. Staff cannot bypass legal hold. Protect active cases, unresolved replacement/review/appeal/acknowledgment, required official records, retention/hold, pending release and shared object references. Shared/public files require explicit review and revocation of all relevant grants before disposal; no destructive cleanup while active references remain. Backups retained independently, disclosed residual copies and recovery obligations; no immediate backup erasure promise. No restoration of disposed content into live views/shares on recovery.

## 3. Execution and reconciliation

1. Policy evaluator selects eligible cases/files in scoped batches; read-only dry-run estimates reclaimable bytes excluding protected/shared/retained objects. Show per-object reason and policy, no sensitive content in billing UI.
2. Authorized review selects retain, file-only or record+files, scope/date/reason, checks active holds, references, shares/publications, output and legal retention; records explicit approval with policy revision. Notify/grace; cancel, extend or reject.
3. Scheduled worker obtains lock/lease and revalidates policy, state, permissions/approval, reference count, pending use and holds immediately before irreversible commit. Race-safe transition to deleting, block new share/download/attachment references, revoke publication and grants, handle existing signed URL expiry/proxy revocation. Hold before irreversible commit blocks; record exact point of no return.
4. Transactional outbox/worker per object, idempotent job ID, bounded batches, backoff/retry, reconciliation. No cross-tenant deletion. Check physical provider state and all references (versioned buckets, delete markers, object lock/retention and provider-specific accounting). BYOS or external connector only deletes if explicitly authorized and supported; otherwise mark external action required, not reclaimed. Never delete provider bucket or unrelated data. No raw secrets in logs.
5. Confirm object disposition and references before adjusting committed managed capacity; no credit for scheduled/failed cleanup or shared bytes retained elsewhere. Update retained record marker or approved full disposition, scoped minimal audit receipt and actual reclaimed byte count. If partial failure, preserve correct unavailable/pending/failed state and retry; do not pretend atomicity across DB and external storage. Record disposal may only remove dependent data after obligations/holds/cleanup verified, retaining required minimal reconciliation evidence. Recovery restores backups in isolation and reapplies approved disposal/tombstones before serving traffic, no accidental re-publication.

No automatic permanent purge merely at quota. Draft cleanup separate eligible owner action and reference check. Failed replacement preserves original file. Review estimates do not promise physical disk shrink. Separate purge of stale temporary uploads only under explicit temporary retention rules.

## 4. Separate capacity entitlements

| Resource | Meter | Upgrade |
|---|---|---|
| Managed files | Actual committed/reserved/retained bytes, provider-specific confirmed reclamation | $10 per purchased decimal TB/month (existing owner-specified rate) |
| Database | Attributable logical data size estimate, documented included rows and calculation | Additional purchased decimal GB/month at approved rate |
| BYOS/connector | Customer-owned bytes/availability where verifiable | Customer provider; no managed file capacity fee; database still counted |
| Platform physical PostgreSQL | Actual disk allocation/usage incl indexes, WAL, system/bloat, compute/IO, backup/headroom | Operator-managed provider scaling, not direct tenant disk purchase |

Maintain private billing account with explicit org/group allocation, includedDatabaseGb, purchasedDatabaseGb, databaseUsedBytes, databaseReservedBytes, measurement timestamp/method, managedStorageTb and separate file counters. One payer entitlement across allocated organizations/groups, count attributable rows once; no payer data access. Define logical estimate based on stored/encoded data and documented attributable overhead: cases, fields, messages, review and status history, file descriptors, group/membership and integration metadata, shares/publications, attributable audit records; shared/system data and provider overhead tracked separately. Do not equate logical per-tenant usage with exact physical disk or sell an isolated dedicated DB unless truly provisioned. Reconcile estimates with measured database relation/index/WAL growth, backups and infrastructure cost; maintain operator reserve and capacity forecasting. No whole-table scan each request. Incremental accounting and periodic reconciliation, size limits and concurrency-safe reservation/admission for writes. Ensure actual global capacity and critical audit/security/cleanup/essential closure headroom independently of tenant limit. Avoid blocking deletes/security actions due to own quota; reserve bounded capacity for critical transitions and monitor failure. Prevent unbounded metadata payloads, enforce limits without unauthorized destructive action. Alert payer and authorized admins at proposed 70/85/95% thresholds; at limit block new capacity-growing work and preserve reads/export and essential security/disposal/approved completion paths. Explicit upgrade confirmation and invoice preview, no hidden overage/auto-upgrade or automatic deletion. Preserve historical contracts. Downgrade below usage requires approved reduction or deferral, never auto purge. Data-only and BYOS continue to use database entitlement; no file TB purchase requirement.

Pricing formula in integer minor units: base + distinct billable staff + managed file TB × 1000 cents + additional DB GB × approved cents per GB + other approved add-ons. Included DB allowance, add-on rate/increment, taxes, proration, grace/cancellation and annual terms require commercial approval and metering validation. Do not set actual price or limits by this plan. Use decimal GB=10^9 bytes, TB=10^12 bytes consistently or clearly disclose any provider-specific units. Proposal for evaluation only: 1 GB included per paid billing account, optional 5 GB increments at $0.50/GB/month; not decided, not live. Compare utilization, compute, backups, I/O, support, margin, public egress and contractual terms. Free plan allowances unresolved.

Provider reference checked 2026-11-30: Supabase Free includes 500 MB database size; paid Pro/Team general-purpose disk includes 8 GB per project, additional provisioned gp3 disk $0.125/GB/month (not tenant logical consumption or full cost). Paid disks may autoscale, operator can manually expand; compute is separate. Provider disk may remain allocated after deletion; ordinary PostgreSQL row deletion/maintenance can make space reusable without immediately reducing provisioned disk or billing. Validate actual selected project, plan, compute and current docs before implementation; no automatic provider changes or promise of savings. References:
- https://supabase.com/docs/guides/platform/billing-on-supabase
- https://supabase.com/docs/guides/platform/manage-your-usage/disk-size
- https://supabase.com/docs/guides/platform/database-size
- https://supabase.com/docs/guides/platform/compute-and-disk

Managed file provider now selected as Backblaze B2. Versioned B2 object deletion by name may leave retained versions; reconcile eligible version IDs, holds/refs and actual provider charges before crediting storage. See [Backblaze implementation](backblaze-hetzner.md). Hetzner self-host is a later operator decision, not customer DB entitlement.

## 5. Proposed schema, API and UI

Portable schema review after inspecting selected project: retention_policies and snapshots; disposal_requests (org/group/case, scope, reason, dates, actor/approval/state); holds/exemptions; disposal_items/jobs/outbox/receipts; object references and actual reclaimed bytes; database_entitlements, capacity_allocations, usage_meter/reservations/reconciliation and alerts; billing events/rate configuration. Composite tenant FKs, RLS on exposed tables, least privilege, server-side commands, no generic destructive PATCH or anon mutation. No raw private data in logs; minimum retained evidence only.

Proposed /api/v1 endpoints (names reviewed later):
- GET /organizations/:orgId/retention/summary, scoped group policy query/update command.
- POST /groups/:groupId/disposal/preview (dry run), POST /groups/:groupId/disposal/requests (scope/decision/date/reason).
- POST /disposal-requests/:requestId/actions (approve, cancel, extend, hold, reject); execution internal worker only; status/audit reads scope checked.
- GET /billing/accounts/:accountId/capacity (separate meters); POST /billing/accounts/:accountId/capacity/quote and confirmed upgrade command; payer verified, no charges until integration.
- Existing /me/files and public/shared endpoints consult deletion/visibility state; retained record shows unavailable marker where authorized; no raw storage keys, no expired URLs.

UI adapt current slate/shared controls, no new workspace. Group Retention tab: policy for submitted files/approval files/records, schedule, review table, explicit decisions, due date, estimated reclaim, blockers, approved/scheduled/disposal/failed status and actual reclamation. Case detail retains decision and file unavailable notice. Settings & Billing > Capacity independent file TB/database GB meters, logical estimate label and measurement time, upgrade quote/confirmation, warnings and authorized usage summaries. No citizen admin controls. Legacy data default retained; no data loss or retroactive schedule.

## 6. Implementation and verification

1. Inspect actual project and group/file schema. Define pure policy/eligibility resolver, typed commands, storage and database meters separately; non-destructive default migrations and RLS tests; verify current Supabase capabilities.
2. Local UI demo of policies/review/estimates and capacity quotes with fictional data; never perform destructive jobs or real billing in prototype.
3. Backend dry-run/approval/grace/hold and revocation state machine; test scoped permissions and reference race, no automatic deletion, retention exceptions and dates.
4. Implement storage adapters/worker/outbox idempotence, retries, verified bytes, backup/restore disposition, external access invalidation; test on isolated fake/test data only with approval.
5. Database logical metering/reservations/reconciliation and separate provider headroom alerts, test concurrency, quota failure, no false usage, BYOS/data-only, separate upgrade/downgrade, critical write reserve, provider disk distinction. Billing after rate/terms approval.
6. Tests: active/held/appealed case denied, separate input/output timing, public/shared revocation, protected/shared reference and versioned bucket, cancellation/extension, approval role scope, failure/partial retry/idempotency, full vs file-only disposal, original status unchanged, no download after effective deletion, no historical content leak, restore honors disposal, no automatic purge at quota/payment expiry, no cross-tenant data access, payer no file authority, no surprise charge. Document test/backup results and update manual only for changed behavior.

No code, migrations, provider plan upgrades, actual deletion, scheduled production job or billing change in this documentation extension.


## Selected payment provider

PayMongo is selected for TalaWorks billing. Initial hosted checkout and invoice-based renewals; provider-verified payment and idempotent server-side entitlement posting, PHP invoice amount locked from approved pricing/FX policy, optional recurring payments only after separate activation and consent. No cross-product secrets, no simulated payment, no live collection until authorized implementation and testing. See [PayMongo billing plan](paymongo-billing.md).
