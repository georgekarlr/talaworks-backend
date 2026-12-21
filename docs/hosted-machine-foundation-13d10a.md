# 13D10A — disabled hosted machine foundation

2026-12-10. Existing production Supabase project, selected by the management connection from the Worker project binding. Predecessor backend 2dd6e81c42c9917a475487d2363c7de6e914c2d1. Actual additive migration acknowledged successful by Supabase; no post-migration verification performed.

## Goals, decisions and before/after

Before: prior D2 canonical domain and multipart tables present, storage gates disabled, no hosted machine roles/private schema, zero storage reservation/attempt/destination rows in prior read-only discovery. After: install ONLY six restricted NOLOGIN/NOINHERIT roles, private schema and empty registry (RLS, disabled default, no policies). No public or private machine functions, machine grants, Auth hook, authenticator membership, machine subjects, credential changes, storage gates, business row changes or Worker deployment. Existing API-only boundary remains. No UI or manual changes.

The existing installer is postgres in the postgres database, with schema and role creation privileges. Read-only implementation discovery identified existing platform DDL event triggers (RLS creation and PostgREST schema notification among them); no platform triggers changed. An additive migration is intentionally selected to avoid business-row mutation and legacy credential changes. Independent backup/restore readiness and provider history remain unestablished; do not infer readiness for later migration/activation.

## Logic and security

Use separate migration source, not edit the interlocked historical 13D7L draft. A single atomic DO block pins installer and expected preconditions, rejects enabled gates and legacy logins, creates only the new role/schema/registry foundation, revokes default schema/table access and enforces empty inaccessible registry invariants within the installation transaction. Any unexpected role membership or ACL rejects the entire DDL block. Only administrative creator membership may exist; no authenticator/cross-role membership. This is not a global proof of role isolation or actual signed token issuance. No grants to application roles. No tests, builds, CI, post-install verification, Google Drive, paid upgrade or other infrastructure.

Migration name: `talaworks_13d10a_disabled_machine_foundation`. Exact submitted SQL retained at [sql/hosted-machine-foundation-13d10a.sql](sql/hosted-machine-foundation-13d10a.sql). Earlier draft remains historical and must not be applied.

## Architecture

```mermaid
flowchart TD
 A[Existing API-only application] --> C[Existing canonical domain database]
 M[Six restricted non-login roles] --> R[Empty private RLS registry]
 R -. later separately installed .-> G[Private guard and restricted issuance]
 G -. later .-> V[Canonical v2 operations]
```

## Cause and solution

Missing hosted identity foundation blocks the consolidated v2 migration. Establish only inert roles and registry first, without touching existing Auth or domain grants. Do not register or enable machine identities prematurely.

## Implementation sequence

1. Establish target/installer and disabled prerequisite context from existing production configuration (read-only implementation discovery).
2. Apply separately scoped, atomic additive foundation (migration acknowledged successful).
3. Prepare and install narrowly scoped private guard and token-hook definitions with issuance still disabled; resolve actual Auth/RLS/ownership compatibility before any grants. Do not use the historical interlocked drafts as executable migrations.
4. Establish actual restricted issuance, canonical v2 migration, durable binding and offline initialization, destination and capacity configuration, legacy writer exclusion, retention/restore and resource controls. Destructive release remains disabled without independent terminal evidence.
5. Register production storage only once enforceable; finished-product testing and bug fixes after implementation as requested.

No verification of installed live state beyond the migration tool's acknowledgment. No assertion that the whole product or security boundary is accepted.
