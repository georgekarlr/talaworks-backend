# 13D10B — disabled machine guard and token hook

2026-12-10. Predecessor 4e32db8ac24e4d3809941eb402c99e372188a4ef. Existing production Supabase database. Migration acknowledged successful, no post-migration verification.

## Goals / before and after

Before: six restricted roles and empty registry. After: four private, separately owned function definitions (claims predicate, machine claims guard, outer guard and token hook). Issuer unconfigured, outer guard hard-denies, token hook unregistered and inaccessible to Auth admin. No new Auth-table grants/policies, machine identities, registry rows, public RPCs, authenticator membership, business data changes, storage gates or Worker deployment. Grant only new registry read columns and a hook-owner read policy. Existing ordinary Auth settings unchanged.

## General and specific logic

Install separately from interlocked historical 13D7M/N. One atomic DO block requires exact inactive foundation and installer, disabled storage gates and legacy logins. Reuse prior function signatures and disabled implementation bodies, with early denial before Auth data reads and hard-deny wrapper. Future restricted issuance must add necessary narrow Auth/principal permissions and issuer pin, deliberately replace deny controls and register hook; ordinary pass-through behavior is not tested. Empty search_path, no external EXECUTE, no permanent CREATE. Installation guards roll back on mismatch.

First submission rejected due to SQL assembly syntax; second rejected because the existing role creator grant permits ADMIN but not SET. Read-only membership discovery showed exactly the postgres membership granted by supabase_admin (ADMIN true, INHERIT false, SET false) on each owner. PostgreSQL 17 allows a role administrator to grant itself a separate membership; temporary installer-issued SET access permits owner assignment. Explicitly revoke function ACLs as creator before transfer, temporarily grant schema CREATE, transfer ownership, revoke CREATE and temporary memberships with exact grantor. Require original membership baseline before and after within the installation transaction. No role privilege escalation survives the committed migration. No unrelated role membership changes. No separate post-migration verification.

## Architecture

```mermaid
flowchart TD
 A[Existing ordinary Auth] --> C[Existing canonical app]
 R[Empty protected registry] --> H[Unregistered private hook]
 G[Private guard owner] --> D[Machine operations denied]
 H --> I[Machine issuance denied]
```

## Cause and solution

Missing private guard/hook definitions block restricted issuance. Install disabled definitions with exact owners while avoiding new access to existing Auth tables. PostgreSQL 17 ownership transfer requires SET membership, so use scoped temporary installer access rather than permanent membership or elevated service roles.

## Implementation sequence

1. Install disabled private guard/hook and new-registry-only read policy (this increment).
2. Resolve actual restricted issuer and canonical operation permissions; establish existing Auth hook configuration, narrowly scoped identity reads and account/credential provisioning. Keep hook unregistered until operational boundary is enforceable.
3. Canonical v2 database migration, durable admission, destination/budget configuration, legacy writer exclusion, retention/backup and restoration controls. Destructive release remains denied.
4. Production registration only when prerequisites enforceable; finished-product testing and fixes after implementation.

Migration: `talaworks_13d10b_disabled_machine_guard_and_hook`. Exact accepted SQL: [sql/hosted-machine-guard-hook-13d10b.sql](sql/hosted-machine-guard-hook-13d10b.sql). References: https://www.postgresql.org/docs/17/sql-grant.html ; https://www.postgresql.org/docs/17/sql-revoke.html ; https://supabase.com/docs/guides/auth/auth-hooks/custom-access-token-hook .

No Google Drive, CI, tests, builds, post-migration verification, credentials, new infrastructure, deployment or user-visible/manual changes. Operational issuance, effective canonical ACL/RLS compatibility, backup/restore and resource/evidence requirements remain unresolved. Not finished product.
