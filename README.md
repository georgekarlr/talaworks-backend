# TalaWorks Backend

Backend foundation for a focused, infrastructure-independent submission and application processing platform.

## Online foundation (first vertical slice)

Native verified password sign-in, organization creation, owner-only group creation, metadata-only intake, authenticated My Submissions/Received, status-only review/approve/reject/complete and event history. See [online pilot implementation](docs/online-pilot.md). No mock fallback. No production readiness claim. SQL candidate must be reviewed, generated into a migration and tested on isolated Supabase before use. Existing file/bridge/billing/retention and broader identity/member plans remain pending.

## Run locally

Requires Node.js 22.18+ (or a supported newer release). No external dependencies are needed for this foundation.

```sh
npm start
npm test
```

The development server binds to 127.0.0.1:8080 by default. Set HOST and PORT in your environment to override them. The sample environment file is documentation; it is not loaded automatically.

| Method | Route | Behavior |
|---|---|---|
| GET | /health or /api/v1/health | Process health |
| GET | /ready | Returns 503 until production dependencies are implemented |

All other routes are unavailable. The internal pricing estimator uses integer minor currency units: base fee + additional member quantity times unit rate + recurring add-ons. No fixed seat packages or real charges are implemented.

## Scope

One canonical TalaWorks principal can authenticate natively or via verified linked external organization accounts, submit applications as citizen, and process cases in multiple authorized organizations. No guest submissions, no Submitter staff role. Organizations are lightweight staff/group contexts, not service hierarchies or broad workspaces. Owner assigns specific group roles to verified organization members. Staff APIs scoped to selected org and group; My Submissions global to authenticated ownership and integrates tracking/recovery. Never merge by email or trust raw ownership IDs. Native/hosted/bridge share one case engine, generic optional approval files, requested replacement same ID and independent repeat new ID. No standalone document import/editor or file versioning, local signature image download only. Optional storage $10/TB/month or BYOS/verified connector; data-only no storage. Billing account distinct from content permissions, unique eligible members per payer. Personal, Organization (preserve legacy Group contracts), Custom. No live auth, identity linking, API, provisioning or billing yet. Supabase Cloud first, portable self-host later. See [submission access](docs/submission-access.md) and [architecture](docs/architecture.md).

A planned user-linked files API lets native users and authorized connected websites list and retrieve current submitted files and released approval files for the verified applicant, scoped to the integration's organization and allowed groups. No standalone user drive, global external lookup or permanent public storage URLs. Separately planned controlled file sharing supports verified recipients, scoped organization access, expiring share links and explicitly approved public publications; anonymous viewing does not permit guest submissions. See [user-linked files API](docs/user-files-api.md) and [controlled file sharing and public publications](docs/file-sharing-publication.md).

Retention and capacity: planned organization/group retention schedules with approved file-only or complete record disposal, default retain, verified reclamation and separate database GB and file TB entitlements. See [retention and capacity plan](docs/retention-capacity.md).

Managed file provider selected: Backblaze B2 private S3-compatible object storage; Cloudflare Workers API/TalaBridge and static hosting/CDN, optional Hyperdrive, Supabase Cloud first and later tested Docker self-host on Hetzner. See [Backblaze and Hetzner implementation plan](docs/backblaze-hetzner.md).

## Deployment policy: cloud first, self-host ready

Keep database migrations, authorization policies and portable application logic under version control. Configure Supabase endpoints and credentials through environment-specific settings rather than hardcoding a project reference. Permanent customer document files remain in explicitly selected TalaWorks-managed or customer-owned storage, independent of Supabase Cloud or self-hosting.

A future move to self-hosted Supabase requires a tested backup and restore, compatible database and service versions, authentication and secret reconfiguration, verification of policies and integrations, a controlled cutover, and a rollback plan. Existing sessions may require users to sign in again. This is a planned capability, not a completed migration.

See [architecture and implementation plan](docs/architecture.md) and [submission identity, authorization and lifecycle plan](docs/submission-access.md).

## Selected Supabase Cloud environment

The owner has designated an existing Supabase Cloud project for the initial TalaWorks development database. Its exact project reference is recorded in the private frontend implementation plan and must be supplied through environment configuration; do not hardcode it in this public repository.

Before applying migrations:
1. Verify authorized access to the selected project and inspect existing schemas, migration history and environment status without changing data.
2. Configure the project URL and publishable key privately; use a server-only database connection string or privileged credentials only where needed. The example environment values are placeholders, and the current starter does not consume them yet.
3. Develop and test versioned schema migrations and authorization policies against a local/test environment before applying reviewed migrations to the selected cloud project.
4. Verify group isolation, applicant ownership, action permissions, backups and recovery before accepting real records.

A subsequent read-only check verified project access, healthy status and an empty public table list and migration history. Reverify before migration. No database mutation, migration or live application connection has been completed.

## Status and safety

Foundation only. No production authentication, billing, database, storage connections, synchronization or deployment is enabled. Do not use with real submission records until integration and security testing are complete. Do not commit credentials or customer data.


## Selected payment provider

PayMongo is selected for TalaWorks billing. Initial hosted checkout and invoice-based renewals; provider-verified payment and idempotent server-side entitlement posting, PHP invoice amount locked from approved pricing/FX policy, optional recurring payments only after separate activation and consent. No cross-product secrets, no simulated payment, no live collection until authorized implementation and testing. See [PayMongo billing plan](docs/paymongo-billing.md).
