# TalaWorks Backend

Backend foundation for a focused, infrastructure-independent submission and application processing platform.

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

Group-first submission platform and TalaBridge. An account creates or joins independent Submission Groups with explicit grants; no mandatory organization, service, department or standalone form. Groups accept files and optional metadata, or metadata only, through native/hosted intake or trusted external websites/APIs. Group approval can be status-only or optionally release generic files (certificates, receipts, permits, or other allowed files); require output files only if configured. No document generator. One case ID and distinct tracking reference per independent application; requested file replacement keeps identity; repeat is new case. No version history, general document import/library, editor or signing API. Download-only visual signature utility is local. Optional managed storage $10/TB/month, BYOS or verified connector; data-only no storage charge. Private billing account can sponsor multiple groups, distinct eligible internal members counted once per payer, never grants content access. Proposed Group tier replaces Organization without changing agreed historical pricing. No actual storage provision or billing.

Supabase Cloud initial Auth/PostgreSQL, portable self-hosted deployment later. Previous project access checked successfully; application not connected and no migrations applied. See [submission access plan](docs/submission-access.md) and [architecture](docs/architecture.md).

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
