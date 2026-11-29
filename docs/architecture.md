# Backend architecture and implementation plan

## Goals and decisions

Start as a modular monolith. TalaWorks focuses on the native submission platform and TalaBridge (hosted shareable forms, trusted external authentication, API and connectors), tracking, workflow and final release. Files are uploaded only in an authorized submission context (requirements, requested replacement or final output); no standalone document import/library, editor or application/file versioning. Electronic Signatures is a local own-signature image download utility only; no backend signature gallery, document stamping or signing workflow. Requested replacements preserve the case ID, explicit repeat applications receive a separate ID, and storage is optional per service. The backend becomes authoritative for membership, pricing, permissions, submissions and official document versions. Each submission has an immutable internal ID and separate public tracking reference; verified applicant ownership and scoped staff permissions govern view, process, deletion and restoration. See [submission identity, authorization and lifecycle](submission-access.md). Customer organizations may choose data-only services, optional paid TalaWorks Storage ($10/TB/month), customer-owned storage or approved external file connectors. Optional organization nodes own their operational database and exchange only permitted events with the central control plane.

## Deployment decision: Supabase Cloud first

Use managed Supabase Cloud initially for PostgreSQL and authentication. The application API remains independently deployable. Use the existing owner-selected Supabase Cloud project as the initial development target; the exact project reference is kept in private project documentation and environment configuration. The preceding read-only project check succeeded and found no public application tables or registered migrations; reverify before changes. Do not create a replacement project, assume the target is empty, or apply migrations until access, existing schema/migration history and environment readiness have been verified. Preserve the ability to move to self-hosted Supabase using Docker on Hetzner or another approved host, and to operate customer-owned nodes later. Do not require a cloud-specific service for core business logic without documenting a portable alternative.

- Version SQL schema migrations, RLS policies, database functions and extension requirements; validate on cloud and a compatible self-hosted test environment before migration.
- Keep project URLs, keys, database connections, auth issuer and related settings environment-specific. Never commit real credentials. Validate tokens and tenant membership on the server; do not expose privileged keys to the browser.
- Use stable application identifiers and versioned API contracts. Keep managed and customer-owned storage adapters separate from Supabase hosting and do not move permanent customer documents into central Supabase Storage by default.
- Maintain independent encrypted backups and a documented restore procedure. Review the cloud plan's backup capabilities and data-location requirements before production use.
- Use standard PostgreSQL/Supabase capabilities where practical. Managed-only services and differences in extensions, Auth, Storage, and platform configuration must be reviewed explicitly.

## Future cloud-to-self-host migration

1. Inventory versions, extensions, auth providers, database schema, policies, jobs, secrets, external integrations, and storage dependencies.
2. Provision a compatible self-hosted test environment; rehearse exporting and restoring roles, schema, and data using the supported Supabase procedure. Preserve user identities and application identifiers; verify migration history and any custom Auth or Storage schema changes.
3. Reconfigure authentication, signing keys, OAuth redirects, email delivery, endpoints and service credentials securely. Plan for invalidated cloud sessions and reauthentication. Transfer any Supabase-hosted objects separately if they exist; customer-owned files remain in their authorized storage locations unless a separate migration is approved.
4. Test data integrity, row counts, tenant isolation, RLS, authentication, workflows, document retrieval, storage authorization, backup recovery and performance on the target.
5. Schedule a controlled write pause or verified synchronization strategy for the final export and cutover. Update deployment configuration and DNS as needed; verify readiness before resuming writes. Keep a rollback plan that accounts for any writes accepted by the new environment.
6. Assume responsibility for self-hosted security updates, monitoring, backups and recovery. Retire the cloud environment only after verification and applicable retention requirements are satisfied.

Official reference: [Restore a Platform Project to Self-Hosted](https://supabase.com/docs/guides/self-hosting/restore-from-platform) and [Self-Hosting](https://supabase.com/docs/guides/self-hosting).

## Before and after

| Before | Target |
|---|---|
| Browser mock services | Versioned authenticated API |
| Local demonstration membership and pricing | Server-derived member counts and versioned prices |
| Browser-local official operations | Authorized transactions with audit records |
| Simulated storage configuration | Customer-owned storage adapters and scoped upload authorization |
| Simulated federation | Policy-filtered asynchronous event exchange |

## Architecture

```text
Native frontend / hosted forms / external websites and APIs
    | authenticated JSON API
Organization API (shared or customer-owned)
    |-- Supabase Cloud (initial PostgreSQL / Auth)
    |   or self-hosted Supabase (future)
    |-- optional storage authorization --> TalaWorks Storage / customer-owned storage / verified connector
    |-- data-only intake (no storage required)
    |-- workflow + audit + transactional outbox
    |
    +-- optional federation --> central control plane
                                  licensing + directory + node coordination
```

## Causes and solutions

- Client state cannot enforce access: verify identity and organization membership on every protected request; use RLS as defense in depth.
- Fixed membership packages cause forced upgrades: use versioned base prices and a recurring additional-member rate; derive billable membership from authoritative records, exclude external applicants and pending invites.
- Storage costs grow with documents: authorize direct uploads to customer storage, verify existence, integrity and scan status before issuing official receipts.
- Distributed edits can conflict: one authoritative owner per official record; read-only released artifacts; idempotent outbox/inbox events.
- Replication can propagate accidental deletion: independent versioned backups and tested recovery, separate from synchronization.

## Implementation sequence

1. Foundation: health API, pure pricing engine, tests, configuration and documentation.
2. Identity and tenant isolation: integrate Supabase Cloud Auth and PostgreSQL through portable configuration, versioned schema migrations, membership lifecycle, role permissions, negative authorization tests.
3. Subscription and licensing: versioned catalog, membership-derived estimates, immutable historical invoices, contract-based plans; payment provider only after configuration and review.
4. Native data-only intake, optional storage adapters, current attachment slots, authorized replacement and separate repeat application policy; scoped transfers, quarantine/scanning, integrity and audit.
5. Forms, submissions, exact case IDs and applicant/staff access, independent view/process/approve/release/delete grants, workflow transitions, task assignments, physical custody, public tracking with minimal disclosure, retention-aware removal/restore and records disposal. Follow [submission access plan](submission-access.md).
6. TalaBridge: hosted forms, trusted identity mapping, one-time launch exchange, API and signed webhooks using shared authorization. Optional federation: node identity, policy-filtered outbox, idempotent delivery, conflict resolution, explicit recovery; no unrestricted replication.
7. Deployment: initial Supabase Cloud integration and independent API hosting; rehearse self-host migration and rollback, health/readiness, backup tests, monitoring, security review.
8. Frontend integration: replace mock services incrementally; preserve existing design and supported read-only preview/form/export operations; integrate exact case routes and permission-aware controls. Provide clear save, pending and failure states. Update user manuals only for changed behavior.

## Optional paid storage

Offer TalaWorks Storage at owner-specified US$10/TB/month in addition to native/bridge software subscriptions. Proposed whole decimal TB capacity billing, with minimum, proration, annual terms, traffic and backup coverage subject to approval. Keep separate authoritative storage entitlements, purchase history, committed/reserved bytes, quotas and explicit expansion. Charge 1000 cents per purchased TB monthly; BYOS and data-only incur no managed-storage capacity charge. Avoid double billing with generic add-ons. Validate all-in provider costs, traffic, requests, backup, support and operational margin before launch. No forced storage purchase, silent overage charges or destructive cancellation; preserve authorized reads/export and retention. Backend must enforce quota/reservations and ownership. No provider selected or live service enabled.

## Focused product boundary

The native platform and TalaBridge share the case engine. Retire general productivity workspaces, document libraries/templates, website builder, independent correspondence/work/records/reporting dashboards. Keep structured forms and service workflows, case assignments, messages, physical custody, authorized queue metrics, decision/release, archive, retention, audit and export within case/service operations. No generic document upload API; require case, slot or authorized final-output scope. No new standalone document or signature storage endpoints. Legacy data remains recoverable and policy-protected; removing a UI module is not authorization to purge history. Storage ($10/TB/month optional managed or BYOS), billing, members, roles and integration configuration remain administrative functions.

## UI boundaries

This repository has no frontend UI. Existing frontend design is retained. New APIs should support clear membership cost previews, precise submission receipts, scoped data, and explicit storage/synchronization states. Frontend integration must not present unimplemented endpoints as functional.

## Current status

Only foundation endpoints and a pure price estimator exist. No real plan catalog, identity, database, tenant isolation, billing, storage adapter, federation, CI or deployment is configured. Supabase Cloud is the selected initial provider; project access was verified in a previous read-only check, but the application is not connected. Do not deploy for production records.
