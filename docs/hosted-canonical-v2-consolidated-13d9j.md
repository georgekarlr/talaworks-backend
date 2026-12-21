# 13D9J — consolidated canonical v2 database candidate and permissions

2026-12-10. Predecessor 13D9I 3ed87fcb6f3620cc93a558d806df7c753a1614fa. Source-only; no Google Drive, CI, tests, builds, database execution, live verification, deployment or new infrastructure.

## Goals and decisions

Consolidate the eight 13D9B–I SQL drafts into one ordered, transaction-scoped v2 candidate with an unconditional interlock and final rollback. Prior drafts remain historical and must not be separately applied. The consolidated file assumes the reviewed prior D2 canonical domain and 13D7 machine foundation; neither is established in production by this commit.

Before: eight dependent SQL drafts, separate revocations but no consolidated v2 permission matrix. After: one canonical v2 candidate, precise role-level grants, owner separation, operation-state RLS, legacy RPC restriction draft and future execution-time ACL guards. No executable production migration yet.

## General and specific logic

- Compose the actual source bodies in dependency order: attempt, capacity, object registry, single publication, multipart, recovery, cutover, receipt. Later replacements remain ordered. Keep a single transaction and explicit interlock; no psql include directives or partial commits. Do not combine this with running individual earlier drafts.
- Correct source-level inconsistencies: applicant commit uses two separate timestamps, so receipt replay now verifies canonical reservation/attachment identity and committed claim instead of requiring equality between independently generated timestamps. Multipart claim and publish enforce existing multipart commit gate. Freeze comparison excludes generated identity columns in BEFORE UPDATE.
- Use existing NOLOGIN transfer and cleanup wrapper owners; dedicated NOLOGIN registry trigger/table owner. Explicit revocations of default platform roles. New state tables use RLS and scoped owner permissions; no raw table grant to external machine roles. Transfer owner receives exact existing canonical helpers, selects and minimum column update privileges required for row locks, not domain business-field update access. Existing canonical RLS policies and effective owner privileges still require review; do not disable RLS or assert compatibility.
- Proposed external role grants: 12 transfer RPCs and 2 inspection-only cleanup RPCs plus exact private counterparts. No destructive recovery grants. Delete open/spend/finish paths unconditionally deny in the consolidated candidate because real independent terminal proof is unavailable. No automatic capacity release for unknown writes or unfinished uploads. This is a conservative scope decision, not completion of destructive cleanup. Authenticator membership, Auth hook/issuer, machine credential provisioning, budget rows and live configuration are intentionally absent.
- Legacy cutover draft retains existing bounded reservation, domain and read functions while revoking obsolete mutation entrypoints. Actual old direct SQL sessions, external credentials, lower-level definer paths, inherited privileges and historical inventory still require resolution. Catalog checks in the draft would run only during a later reviewed migration; none executed here. Need exact ownership/dependency/RLS review on prerequisite D2 relations, especially existing strict machine/domain function grant inventories and legacy owner call chains. Canonical data reads and row-lock grants in this candidate are proposals, not established effective privileges.
- Registry uniqueness and retained evidence must survive restore. Before any future actual migration, arrange recoverable backup, quiesce writers, inventory historical rows and versions, confirm no unresolved old credentials, define reviewed limits and restore controls. Avoid destructive down migration: preserve identities, attempt/receipt/uncertainty rows, remove access first, retain data and roll forward with corrective migration. No drop/cascade/reset or reclaimed quota based on absence.
- No frontend/API contract change and no user manual update. Existing UI, hidden filenames and production API-only boundary stay unchanged.

## Architecture

```mermaid
flowchart TD
 T[Transfer machine role] --> W[Exact transfer invoker and NOLOGIN owner]
 I[Cleanup machine role] --> O[Inspection-only owner]
 W --> A[Private attempt and dispatch state]
 O --> F[Frozen attempt and observation archive]
 A --> D[Existing canonical domain functions]
 D --> R[Opaque identity registry]
 O -. deletion denied .-> X[Destructive release unavailable]
 P[Production entrypoint] -. storage disabled .-> T
```

## Cause and solution

The draft fragments define dependent objects and different stages of permissions; running them individually or granting a machine broad schema access would be unsafe. Consolidate in order, pin purpose-specific wrappers, withhold unsupported destructive release and make the remaining prerequisites explicit.

## Implementation sequence

1. Consolidate actual 13D9B–I source into a single interlocked SQL candidate; correct identified source inconsistencies (this increment).
2. Add proposed owner assignments, exact role grants, operation-state RLS and future ACL assertions (this increment).
3. Resolve real production admission and canonical owner/RLS/ACL compatibility with the prerequisite machine/domain foundation; retire legacy writers, establish actual identities and reviewed budget/restore controls. Keep deletion unavailable without independent proof.
4. Finalize migration and serving registration only after these conditions are established. If prerequisites cannot be met within the existing architecture, state the specific blocker instead of further speculative interfaces.
5. Finished-product testing and bug fixes after implementation. No manual changes unless user workflow changes.

## Files

- Consolidated SQL candidate: [hosted-canonical-v2-consolidated-13d9j.sql](sql/hosted-canonical-v2-consolidated-13d9j.sql).
- Earlier SQL drafts remain design history; the consolidated file is the v2 source of record pending review.

No SQL was applied, no tests run, no credentials or production configuration changed. The migration and permission design are untested and not accepted for production. No claim that all prerequisite functions, ACLs, RLS, or roles exist on a live database.
