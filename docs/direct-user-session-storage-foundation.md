# Direct user-session storage foundation — stage-1

## Goals and decisions
Consolidate the existing real-user storage authorization source without starting a machine account, mounting a storage endpoint, changing database roles, issuing credentials or executing a migration. Preserve existing frontend UI and manual. Intermediate CI/testing remains deferred.

## Before / after
Before: stage-1 held the canonical ledger SQL but not the user-session proof and wrapper sources. The later draft transport imported its operation names and types from machine-token modules and listed a scope-resolution operation whose fixed wrapper was not present in 13D16C. After: the three original closed 13D16A–C SQL sources are present, with a standalone operation inventory, proof primitive, bounded JSON transport and request-owned user RPC client. The current inventory is intentionally aligned to the 24 fixed public wrappers in 13D16C; scope resolution and two recovery operations are not part of this checkpoint. They remain separate unfinished dependencies.

## Architecture
```mermaid
flowchart LR
 U[Existing verified user session] --> W[Future storage runtime]
 W --> P[Request-owned typed RPC port]
 P --> R[Fixed closed user RPC]
 R --> A[Private user-session wrapper]
 A --> L[Canonical ledger and domain checks]
 W -. existing provider adapter .-> B[Private object store]
```

## General and specific logic
- Keep the historical SQL blobs unchanged in docs/sql, with their original prerequisites and closed external ACLs. They are source candidates, not a declaration that any schema is installed. The historical registry and role assumptions require reconciliation against the current architecture.
- Derive the proof operation allowlist from the current fixed contract rather than maintaining a duplicate list. Separate canonical transfer operation names and structural ports from the historical machine client. Keep the bounded JSON response utility independent of credential acquisition.
- Real-user port requires a request-owned actor/session and server-controlled proof configuration; operation names and argument inventories are fixed. No browser signing surface, arbitrary RPC path, machine password or service-role transport. No public route registration, environment provisioning, external calls, or new permissions.
- The 24-entry inventory is a deliberate subset of the later review branch. Later scope-resolution and recovery wrappers need their own complete dependency consolidation. The user storage factory is not yet attached to application dispatch or the legacy storage adapters.

## Implementation sequence
1. Preserve the closed SQL proof, private wrapper and fixed public wrapper sources; consolidate the matching independent TypeScript port (this commit).
2. Consolidate user-session runtime repositories and adapter interfaces, reusing current domain types; resolve missing scope/recovery dependencies and reconcile the historical role/registry preconditions without activating machine authentication.
3. Integrate the user-scoped request composition, authorization and storage route contracts. Resolve the quota schema and ownership projection dependencies together.
4. Complete product implementation, then run consolidated verification and fix actual failures.

## UI and manual
No user-facing change. Reuse existing Capacity & Billing and attachment workflows, existing components and no filename exposure. No manual edit.

## Limitations
The SQL, TypeScript source and cross-module compatibility have not been built or tested. No migration, grants, activation, deployment or live storage operation was performed. The inherited SQL prerequisites, current schema compatibility, and runtime composition are still outstanding.
