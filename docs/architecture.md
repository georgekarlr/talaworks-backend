# Backend architecture and implementation plan

Updated: 2026-11-30.

## Goals and decisions

TalaWorks is a lightweight authenticated application processing platform and bridge. One canonical principal can sign in with native Tala auth or verified external organization account; explicit verified linking supports multiple external identities including same email, never automatic email merge. No guest submissions or Submitter staff role. Organization is minimal staff context/group container, not mandatory for citizens, no Services. Owner manages organization members and assigns per-group roles; active org membership and group/action grant required for staff. My Submissions global to verified ownership and tracking. External-only applicants need no second registration; account recovery via native/provider sign-in, linked accounts independently verified. Native and bridge share API. No broad workspace, document import/editor, file versioning or signing API. Generic optional approval files, requested replacement same case, repeat separate. Optional managed storage $10/TB/month or BYOS/connector; separate payer from group grants. See [submission access plan](submission-access.md).

## Deployment and portability

Modular monolith, Node/TypeScript foundation, Supabase Cloud Auth/PostgreSQL/RLS initially, future compatible self-hosted Supabase or optional nodes. Owner-selected project checked healthy and accessible with empty public tables/migrations in previous review; recheck before work. Exact project reference in private frontend documentation/config. No replacement project. Use environment endpoints/credentials/issuer, portable SQL migrations, RLS and extension requirements; keep privileged keys server-only. Storage adapters independent of DB hosting. Verify current provider docs before integration.

Future self-host migration: inventory dependencies, versions, extensions, identity mappings, policies, redirects, jobs, keys and files; provision compatible test environment, export/restore schema/data/roles, preserve group/case IDs and identity mapping, configure auth/OAuth/email/secrets, separately transfer any hosted objects, verify RLS/tenant isolation and integrity, backup/restore, controlled write pause/cutover/rollback (account for new writes), reauthenticate if required. Customer or managed storage need not migrate when endpoint unchanged. Independent backup and security/monitoring responsibilities. Reference: https://supabase.com/docs/guides/self-hosting/restore-from-platform. Optional federation one authoritative group/case owner, policy-scoped outbox/inbox, no unrestricted replication; backup separate.

## Architecture

```text
Native Tala authentication | trusted organization authentication
                         |
                  verified canonical principal
                    |                    |
         owned My Submissions      organization staff context
                                  active membership + group grant
                    +----- unified case API -----+
                         |                      |
                   org/group/case          separate billing allocation
                         |
                  Supabase Auth/Postgres/RLS
                  audit/outbox + optional file adapters
                  $10/TB managed/BYOS/connector
```

Backend derives actor from verified session; no caller-supplied identity/role. Explicit authenticated link/unlink/recovery with fresh proof of both accounts when linking, unique provider issuer/subject namespace, audit, collision/replay/last-method protection. Owner group assignments and revocation, safe list/detail/exports, typed action commands, composite org/group/case constraints, scoped storage. Public link requires authentication before intake; public tracking if retained minimal status only. No raw free text, private files or anonymous ownership. One email may have multiple separately verified external accounts. Group or org removal revokes staff rights, not applicant ownership. Payer/selected context/linked account alone no grant.

## Before and after / causes and solutions

| Before | Target |
|---|---|
| Separate staff/applicant identities or guest | Canonical verified principal; no guest |
| Independent groups | Lightweight organization selector and group membership |
| Submitter role | Authenticated own-case applicant |
| Unscoped received | Active selected org and authorized group |
| Reference-dependent tracking | My Submissions plus verified recovery |
| Whole-record mutation and raw returns | Typed server actions and role-safe projections |
| File versions | Current slot replacement or new independent repeat |
| Fixed storage | Optional managed $10/TB / BYOS / data only |

No unrestricted updates, automatic email linking, cross-org/grant inheritance, broad legacy export, premature receipt or destructive cleanup. RLS restricted identity tests, idempotency, quota reservations, audit and retention safeguards.

## User-linked files API

Expose a read-only case-linked file index through native /me/files and delegated TalaBridge user access. Native user sees eligible own files across linked organizations; external integration is restricted to its own organization and explicitly authorized groups, even for the same linked principal. List safe metadata, current submitted files and explicitly released approval files only; authorize each download separately using short-lived scoped transfer. Staff access remains case/group authorized. No arbitrary user ID/email lookup, public URLs, duplicate storage or document-library upload. See [user-linked files API](user-files-api.md) for contract, token scope, state rules and tests. Include in native file API milestone before external bridge delegation.

## Controlled sharing and public files

Extend user-linked files with distinct restricted user, organization-policy, expiring shared link and explicit public publication modes. Default private. Only approved eligible case files can be shared; anonymous publication limited by disclosure review and no public user enumeration. Public collection alias scoped to one organization, never canonical principal. Public API returns approved metadata and rechecks download authorization; private buckets, revocation/expiry, safe caching and access audit. Approval/release is not publication, no guest submission. Public egress part of storage cost model. See [controlled sharing/publication](file-sharing-publication.md). Implement after scoped private files and before public deployment with restricted/anonymous security tests.

## Pricing and storage

Three plans Personal, Organization (restore label; preserve Group contracts), Custom. Provisional $29 base including one member + $1 additional unique active internal member per payer, no separate base per group in same account. One explicit allocation per paid group, accepted/audited transfer; payer has no content privilege. Count union of eligible members, not sum of memberships; public/submit-only, invited/former excluded, retained-access leave included. Preserve prior agreements/invoices, no unapproved billing. Personal limits/terms undecided. Managed storage $10/TB/month owner-specified; proposed whole decimal TB, terms/traffic/backup/proration unresolved. Server pricing safe integer minor units; no double charge or storage charge for BYOS/data-only. Quota and committed/reserved bytes enforced across allocated groups, scope file permissions to group/case, no silent overage/upgrades/fallback or destructive cancellation. Provider economics/security/durability and legal requirements before paid launch; Backblaze B2 selected for managed files.

## Retention and database capacity

Separate managed file TB ($10/TB/month) and attributable logical database GB meters with independently configurable entitlements/upgrade quotes. Actual provider disk, WAL/indexes, backups and compute are monitored separately by operator. Database add-on pricing/inclusion unresolved, no automatic charge. Default retention, independent group input/output/record policies, explicit dates and authorized disposal decisions; file-only disposal preserves case decision, full disposition requires separate approval. Hold/reference/share/publication checks, outbox worker, actual verified reclamation, backup recovery and critical capacity reserve. No destructive quota enforcement. See [retention and capacity](retention-capacity.md).

Customer-facing product boundary: native sign-in is TalaWorks Authentication, managed file capacity is TalaWorks Storage ($10/TB/month), and database capacity is presented in GB. Do not expose managed infrastructure provider names, internal endpoints/project identifiers, wholesale rates, raw object keys or provider errors in ordinary frontend UI, customer docs or metadata. Keep provider choice, credentials and cost model in operator/backend configuration and engineering documentation. Return safe generic user-facing status/errors; use branded scoped application/API endpoints for file transfer and authentication where supported and tested. Direct presigned provider URLs can reveal infrastructure in browser network inspection; when URL neutrality is required use a branded authorized streaming/transfer gateway with tested file size, performance, egress and revocation, without compromising auth protocol validation. BYOS administrators may still configure their own provider details. Provider-neutral branding does not replace access control or legally/contractually required accurate privacy and subprocessor disclosures.

## Selected managed storage and self-host target

Backblaze B2 is selected for managed file bytes; provider-neutral private adapter, BYOS and metadata-only remain. Cloudflare Workers/TalaBridge and static hosting, optional Hyperdrive, Queues/Cron, private delivery authorization. B2 remains unchanged during tested Supabase Cloud to Hetzner Docker migration, preserve metadata/IDs/grants and backup/restore. No public bucket, provider version history in product or automatic migration. See [Backblaze and Hetzner implementation and economics](backblaze-hetzner.md).

## Implementation sequence

1. Preserve current foundation, inspect project/frontend and migration assumptions. Test SQL migrations for principals/auth identities, organizations/memberships, groups/grants and billing allocations.
2. Native auth, secure linking/recovery and RLS; owner organization/group assignments, scoped received and global owned cases, authenticated intake only. No real records until isolated.
3. Optional storage adapters, current slot replacements and independent repeat eligibility, typed processing/assignment/messages/decision/release, public tracking, archive/retention/audit.
4. Hosted group share links, trusted OIDC or server handoff scoped to group, same APIs, external metadata, signed webhooks. Test identity spoofing, replay, callbacks, revocation, cross-group access.
5. Frontend integration, migration/read-only recovery, test/build/backup/recovery, manual changes only behavior. Paid storage and subscription billing after entitlement/operational validation. Self-host/federation later if justified.

## UI boundaries and current status

No frontend in backend repo. Adapt existing frontend design, simplify group-first UI. Data only through authorized queries/commands. No generic import, signature storage or editor endpoints. Foundation health and pricing utility only; no real schema/Auth/RLS/case API/bridge/storage/billing/deployment. Documentation is not deployment. Do not use with real submissions.


## Selected payment provider

PayMongo is selected for TalaWorks billing. Initial hosted checkout and invoice-based renewals; provider-verified payment and idempotent server-side entitlement posting, PHP invoice amount locked from approved pricing/FX policy, optional recurring payments only after separate activation and consent. No cross-product secrets, no simulated payment, no live collection until authorized implementation and testing. See [PayMongo billing plan](paymongo-billing.md).
