# Backblaze B2 managed storage and Hetzner self-host migration plan

Updated 2026-11-30. Planning only. Owner selects Backblaze B2 for TalaWorks managed files. Supabase Cloud remains initial database/auth deployment, future self-hosted Docker on Hetzner subject to workload and operational approval. See [architecture](architecture.md), [submission access](submission-access.md), [retention and capacity](retention-capacity.md), [user files API](user-files-api.md) and [file sharing](file-sharing-publication.md).

## 1. Goals and decisions

Cloudflare Workers for API/TalaBridge, static Pages if existing or Workers Static Assets for new deployment, CDN for public static assets and approved public file delivery, optional Hyperdrive for PostgreSQL connections, Queues/Cron for bounded outbox/retention jobs. Supabase Auth/Postgres and RLS initially Cloud, future compatible self-hosted Supabase. Backblaze B2 S3-compatible pay-as-you-go as selected managed file provider independent of database host. BYOS/approved connectors and data-only remain optional. No generic user drive, guest intake, application/file versioning or public bucket. Same case-linked file resolver for native, bridge, shared and published views. No infrastructure provision or secrets in this change.

## 2. Architecture

```text
Browser / external websites
     | Cloudflare DNS / CDN / static frontend
     v
Workers API / TalaBridge -- outbox -> Queues / Cron -> scoped jobs
     | verified identity + organization/group/case/file authorization
     +---- Supabase Auth + Postgres (Hyperdrive optional)
     |        Cloud first -> tested Hetzner Docker migration
     |
     +---- private B2 adapter (unchanged during database migration)
              direct signed upload / authorized streamed download
              customer BYOS / connector alternatives
Independent encrypted DB and file backups + monitored restore
```

Customer-facing product boundary: native sign-in is TalaWorks Authentication, managed file capacity is TalaWorks Storage ($10/TB/month), and database capacity is presented in GB. Do not expose managed infrastructure provider names, internal endpoints/project identifiers, wholesale rates, raw object keys or provider errors in ordinary frontend UI, customer docs or metadata. Keep provider choice, credentials and cost model in operator/backend configuration and engineering documentation. Return safe generic user-facing status/errors; use branded scoped application/API endpoints for file transfer and authentication where supported and tested. Direct presigned provider URLs can reveal infrastructure in browser network inspection; when URL neutrality is required use a branded authorized streaming/transfer gateway with tested file size, performance, egress and revocation, without compromising auth protocol validation. BYOS administrators may still configure their own provider details. Provider-neutral branding does not replace access control or legally/contractually required accurate privacy and subprocessor disclosures.

## 3. Backblaze implementation

Define composable provider-neutral object adapter: authorize upload, validate object, authorize download/stream, delete eligible object/version, reconcile usage. Implement B2 regional S3-compatible endpoint with scoped application keys, environment-specific private buckets, server secrets, TLS; no public-read bucket for submissions. Opaque unique object key scoped to organization/group/case/slot/output, no applicant name/email or visible original filename. Maintain provider-specific object/version IDs privately; product still one current file per slot. Reserve bytes and create staged upload session against verified actor, allowed group/case and size/type/count; short-lived signed PUT/multipart or controlled upload path, exact CORS/origin where needed. Sign only permitted object/key/method, avoid overwrite and unbounded upload, verify actual size/type/checksum/content scan and durable commit before receipt. Do not trust caller file metadata or assume ETag always checksum. Malware scanning service/runtime and larger file support require separate tested design. Expire abandoned uploads via approved staging lifecycle, abort multipart, reconcile reservations and actual provider charges. Replacement creates distinct object and atomically swaps current reference; failure preserves prior file. Approval outputs distinct, released immutable; no auto publication.

Download checks shared resolver on every request; short-lived signed URL or Worker streaming via B2 authenticated upstream with safe Content-Disposition and private/no-store for private data; no URL/token logs or arbitrary URL fetch. Validate CDN and origin authentication; no caching private content or cross-user cache keys. Deliberate public publications only, approved projection/cache TTL and revoke/purge; never public bucket listing. Backblaze Cloudflare eligible delivery can avoid B2 egress fees, direct/nonpartner traffic subject to actual free allowance and pricing; verify service terms and route, Workers requests/CPU etc. Do not promise free unlimited delivery. Avoid routing large file bytes through VPS when direct authorized object transfer fits.

B2 object versions/delete markers are provider internals, not product versions. Deletion by name may leave older versions. Retention worker checks scope, holds, refs, publication revocation, eligible provider version IDs, locks/retention and backup obligations, verifies actual removal before reclaiming bytes. Never broad bucket cleanup or lifecycle auto-delete required case files. Meter actual primary + retained/staged provider bytes and backup costs separately; account logical sold entitlement $10/TB/month and independent database GB. No hidden upgrade or automatic purge.

## 4. Cloud to Hetzner migration, no file-byte migration by default

Choose EU or Singapore after latency, residency, customer contract, availability and cost tests. Singapore closer to Philippine users but may cost more. Full self-hosted Supabase Docker recommended starting resource profile verified against current docs (at least recommended 4 cores/8 GB RAM/80 GB SSD for full stack, test actual headroom). Shared vCPU cost-optimized plans not guaranteed available or sufficient. Single server is not high availability. Production may need dedicated CPU, replica/failover, separate monitoring, persistent volume capacity, encrypted offsite DB backups, restore drills, SMTP, logs, patching, operator/on-call and security support. Backups/snapshots not sufficient for attached volumes and not replacement for DB consistent backup/WAL. Cloudflare Hyperdrive optional with least-privilege DB role, secure TLS/network connectivity and verified per-transaction identity/RLS or equally scoped backend commands; no stale permission/identity result caching, no exposure of privileged postgres endpoint. Keep API and auth endpoints environment-specific and secrets private; use actual supported provider versions and migration guides.

Before/after: Cloud Auth/Postgres -> Hetzner self-host Auth/Postgres; Cloudflare API/static/frontend unchanged except config; B2 private files unchanged if endpoint/IDs retained, no bulk file copy, no public links; canonical IDs/group grants/case refs/policies/retention preserved.

Sequence: (1) benchmark baseline, costs, traffic/DB growth, assess data location and recovery objectives; (2) provision only after approval isolated test instance, pin compatible Docker services and extensions, harden TLS/firewall/private DB/admin access/secrets; (3) test export/import using official Supabase platform-to-self-host restore guide, migrate schemas/data/auth user IDs, external identity mapping, RLS/grants, group/case/file refs, billing reservations, outbox/job state and sharing/retention; review auth JWT/issuer/keys/redirects/provider/SMTP and require reauthentication if needed, no password/secret leakage; (4) verify counts/checksums and B2 refs against authorized metadata, restricted identity tests, scoped access/revocation, replacement, release, public share and hold; test backup restore, load, latency, failure/recovery and cost; (5) approved maintenance/single-writer cutover with intake freeze, final consistent export/restore or supported replication strategy, no split brain, change auth/backend/Hyperdrive endpoints, smoke tests; (6) rollback plan accounts for writes after cutover, do not blindly restore old state, retain cloud source read-only for approved interval, revoke old secrets/sessions and retire only after reconciliation and acceptance.

## 5. Economics assumptions (USD, 2026-11-30 planning snapshot)

Provider references: B2 $6.95/TB/30 days actual average bytes; free egress up to 3x average monthly stored and eligible partner delivery; verify live terms. Supabase Pro $25 includes $10 compute credit, Micro ~$10, Medium ~$60, Large ~$111, additional gp3 disk $0.125/GB beyond 8 GB. Cloudflare Workers $5 base, 10m requests and 30m CPU ms incl, $0.30/m extra requests, $0.02/m extra CPU ms; Hyperdrive included, other overages/queue/observability subject to usage. Hetzner June 15 2026 official USD price notice (excl VAT/IPv4): EU CX33 $9.99, CX43 $18.49, CX53 $34.99; Singapore CPX32 $57.99, CPX42 $109.99, CPX52 $158.49; confirm actual checkout and availability. Server backup add-on 20% server cost; modeled $1 IP allowance and $5/$10/$20 offsite DB backup/misc allowance per scale. No HA/extra volumes assumed; not performance-equivalent or capacity guarantee. Added self-host operations $50/$100/$200 monthly illustrative, separate from common operating budget. 10/50/200 customers avg 20 staff, $29+19+$10=$58/org, sold 1TB each, 50% actual utilization, full independent file backup budget at B2 rate => $6.95/org primary+backup. 200k requests/org at 5ms CPU, payment fee assumed 3%+$0.30 per invoice, common operating budget $200/$600/$2500. DB add-on revenue omitted, no tax/founder pay/development/HA/cutover costs. Common monthly cost excluding DB host: $294.90/$1054.90/$4315.40. Managed DB $25/$78/$137.50 (8/32/100 GB, rounded compute). EU VPS+20%+IP+offsite allowance $17.99/$33.19/$62.99; Singapore $75.59/$142.99/$211.19. Total modeled surplus cloud $260.10/$1767.10/$7147.10, EU including extra ops $217.11/$1711.91/$7021.61, Singapore including extra ops $159.51/$1602.11/$6873.41. EU infrastructure-only savings $7.01/$44.81/$74.51 monthly vs cloud, not net savings with modeled extra ops. Singapore more expensive at these assumptions. Actual bill and performance depend on load, MAU, disk/IO, network, backups, tax, availability and operator labor. Storage contribution primary only $3.05/TB fully used, full backup at same rate yields loss $3.90/TB fully used; choose independently validated backup budget, not compromise safety. No guaranteed profits or auto migration trigger; proceed only if benchmarked net savings or justified control/residency outweigh operational risk.

Sources:
- https://www.backblaze.com/cloud-storage/pricing
- https://www.backblaze.com/apidocs/introduction-to-the-s3-compatible-api
- https://www.backblaze.com/docs/cloud-storage-deliver-private-backblaze-b2-content-through-cloudflare-cdn
- https://supabase.com/docs/guides/platform/manage-your-usage/compute
- https://supabase.com/docs/guides/platform/manage-your-usage/disk-size
- https://supabase.com/docs/guides/self-hosting/docker
- https://supabase.com/docs/guides/self-hosting/restore-from-platform
- https://developers.cloudflare.com/workers/platform/pricing/
- https://developers.cloudflare.com/hyperdrive/platform/pricing/
- https://docs.hetzner.com/general/infrastructure-and-availability/price-adjustment/
- https://docs.hetzner.com/cloud/billing/faq/
- https://docs.hetzner.com/cloud/servers/backups-snapshots/overview/

## 6. Implementation and verification

1. Inspect current selected Supabase, current provider docs/changelog and source; test portable schema and group authorization first. Select private B2 test buckets only with approved credentials/provisioning.
2. Build provider-neutral B2 adapter, scoped transfer/reservation/validation and current-file transaction; test errors, retries, cross-org denies, quota, multipart, retention and no leaked secrets.
3. Connect applicant/staff/external file APIs, sharing/publication policy and revocation, worker cleanup, actual storage reconciliation and backup restore; validate CDN/egress/cost. UI existing design, managed storage label and usage/readiness/transfer state; no new workspace or visible filenames. Update manual only for actual behavior.
4. Benchmark and pilot Cloudflare+Supabase Cloud+B2. Validate actual revenue, backup/egress and compute budgets; no commercial promise before testing.
5. Rehearse Hetzner migration with non-production data and backup/restore, authentication/identity/permissions, performance and operational budget; production move only after explicit approval, safe cutover and rollback.

Documentation only. No infrastructure or service deployment, B2 bucket, database migration, or billing change.
