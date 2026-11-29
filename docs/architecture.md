# Backend architecture and implementation plan

Updated: 2026-11-29.

## Goals and decisions

TalaWorks is a group-first submission platform and integration bridge, not a general workspace. Native and external websites share one case engine. Independent Submission Groups own their intake rules, members/grants, current attachments/optional metadata, processing and tracking. No mandatory organization/service hierarchy, standalone form/document library/import/editor, application/file versioning or signing API. Electronic Signatures local own visual PNG download only. Requested replacement retains case identity; repeat submission is a separate case. Storage optional: data-only, TalaWorks Storage $10/TB/month, BYOS or verified connector. Private billing account sponsors groups, not content authority. See [submission access plan](submission-access.md).

## Deployment and portability

Modular monolith, Node/TypeScript foundation, Supabase Cloud Auth/PostgreSQL/RLS initially, future compatible self-hosted Supabase or optional nodes. Owner-selected project checked healthy and accessible with empty public tables/migrations in previous review; recheck before work. Exact project reference in private frontend documentation/config. No replacement project. Use environment endpoints/credentials/issuer, portable SQL migrations, RLS and extension requirements; keep privileged keys server-only. Storage adapters independent of DB hosting. Verify current provider docs before integration.

Future self-host migration: inventory dependencies, versions, extensions, identity mappings, policies, redirects, jobs, keys and files; provision compatible test environment, export/restore schema/data/roles, preserve group/case IDs and identity mapping, configure auth/OAuth/email/secrets, separately transfer any hosted objects, verify RLS/tenant isolation and integrity, backup/restore, controlled write pause/cutover/rollback (account for new writes), reauthenticate if required. Customer or managed storage need not migrate when endpoint unchanged. Independent backup and security/monitoring responsibilities. Reference: https://supabase.com/docs/guides/self-hosting/restore-from-platform. Optional federation one authoritative group/case owner, policy-scoped outbox/inbox, no unrestricted replication; backup separate.

## Architecture

```text
Native / hosted group upload / external website
                 |
        authenticated API + TalaBridge
                 |
        verified identity + group/action authorization
                 |
        group settings + submission commands/queries
                 |                    |
          PostgreSQL/RLS           optional file adapter
          audit/outbox             $10/TB managed / BYOS / connector
                 |
          billing account + explicit group allocations
          (no group content privilege)
```

Separate frontend repository, typed service interfaces. Shared domain validation for native and bridge. Server authoritative for IDs, receipts, scoped membership/action, pricing/quota, state transitions and audit. Public tracking separate safe projection, rate-limited, not auth. Each file operation case/slot/final-output scoped. Group approval output policy supports status-only (default), optional files, required files. Generic externally prepared approval files, not document types/templates/generators; separate approve and release grants, durable validated storage and authorized applicant download. Required output/acknowledgment gates completion; no public download by reference. No broad workspace APIs. Retention/holds and legacy authorized recovery remain.

## Before and after / causes and solutions

| Before | Target |
|---|---|
| Organization/service hierarchy | Independent named groups and optional group metadata/settings |
| Org-wide permissions | Group grants and verified own-case access; explicit scoped actions |
| File versions | Requested exchange of current slot, separate repeat case |
| Browser mock services | Authenticated APIs and RLS, scoped projections |
| Per-org pricing | Private payer sponsors groups; distinct member count, no duplicate base |
| Storage assumed | Data-only, optional paid managed capacity, BYOS or connector |
| Separate document/work modules | Case-only files, assignments/messages/retention/tracking |
| Standalone portal only | Native + hosted upload + trusted bridge/API |

Avoid client-controlled owner or permission, raw record updates, receipt before storage validation, public note exposure, duplicate retries, cross-group child records or storage references, destructive deletion and hidden payer access. Use transactional commands, composite group constraints, explicit role grants, restricted RLS tests, safe projections, idempotency, quota reservations, retention-safe cleanup and independent backups.

## Pricing and storage

Three plans Personal, Group (proposed Organization rename), Custom. Provisional $29 base including one member + $1 additional unique active internal member per payer, no separate base per group in same account. One explicit allocation per paid group, accepted/audited transfer; payer has no content privilege. Count union of eligible members, not sum of memberships; public/submit-only, invited/former excluded, retained-access leave included. Preserve prior agreements/invoices, no unapproved billing. Personal limits/terms undecided. Managed storage $10/TB/month owner-specified; proposed whole decimal TB, terms/traffic/backup/proration unresolved. Server pricing safe integer minor units; no double charge or storage charge for BYOS/data-only. Quota and committed/reserved bytes enforced across allocated groups, scope file permissions to group/case, no silent overage/upgrades/fallback or destructive cancellation. Provider economics/security/durability and legal requirements before paid launch; no provider selected.

## Implementation sequence

1. Preserve current foundation, inspect selected project and latest frontend, confirm data migration and commercial assumptions. Version SQL test migrations for groups, principals/members/grants and billing allocations.
2. Auth/RLS and scoped group create/join/settings, owned/received/exact case reads, native data-only and file-enabled intake; no real records until isolated.
3. Optional storage adapters, current slot replacements and independent repeat eligibility, typed processing/assignment/messages/decision/release, public tracking, archive/retention/audit.
4. Hosted group share links, trusted OIDC or server handoff scoped to group, same APIs, external metadata, signed webhooks. Test identity spoofing, replay, callbacks, revocation, cross-group access.
5. Frontend integration, migration/read-only recovery, test/build/backup/recovery, manual changes only behavior. Paid storage and subscription billing after entitlement/operational validation. Self-host/federation later if justified.

## UI boundaries and current status

No frontend in backend repo. Adapt existing frontend design, simplify group-first UI. Data only through authorized queries/commands. No generic import, signature storage or editor endpoints. Foundation health and pricing utility only; no real schema/Auth/RLS/case API/bridge/storage/billing/deployment. Documentation is not deployment. Do not use with real submissions.
