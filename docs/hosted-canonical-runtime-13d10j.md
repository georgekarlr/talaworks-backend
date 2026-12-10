# 13D10J — runtime transport reconciliation and legacy database retirement (partial)

2026-12-10. Predecessor f9e807cc9e215a1097a8a29ac8558444e84d3585. Existing production migration acknowledged by Supabase; no post-migration verification. Worker changes are source only, not deployed.

## Goals / decisions / before and after

Before: duplicate manually maintained RPC allowlists, read admission able to reach transfer mutations, candidate recovery carried a destructive branch and required deletion-capable inspection credentials, and 34 explicit legacy database function grants remained. After: fixed client-map derived canonical domain/v2 inventories; read lease excludes reservation/command/provider mutation calls; shared ordinary RPC allowlist; private inspection-only recovery with list-only capability requirements; exact legacy database EXECUTE grants retired. No identity activation, budgets, provider calls/keys, deployment, cleanup flags, physical capacity release or UI change. Original cleanup runtime remains historical/unregistered; canonical recovery cannot call it. No manual change.

## General and specific logic

Derive canonical retained RPC permission from actual domain client maps and canonical v2 client names. Exclude legacy claim/record/commit, probes, cleanup and unknown RPCs. Read lease allows known read RPC subset and only B2 authorization, bucket lookup and download; write leases retain bounded existing provider paths. No arbitrary provider route. The adapter's separate reconcileFinished helper uses b2_get_file_info, but the canonical serving path currently uses exact-generation SHA-256 readback, not reconcileFinished; do not expand allowlist for an unused call. This corrects initial transport mismatch concern without adding a new network operation. Preserve native verifier, scoped transport and call cap; 204/205 response body normalized. No claim that actual route call budget, CPU/memory or runtime integration has been exercised.

Private recovery: only open/observe fixed RPCs, only exact list operations; no delete/cancel/finish/spend RPC, no terminal proof injection, no deletion or quota release. New read/list-only B2 access mode requires listFiles and listBuckets and permits listAllBucketNames; rejects writeFiles/deleteFiles. Shared multipart evidence adapter exposes only inspect and recoverPart for inspection. Existing deletion-capable adapter left unchanged for legacy historical use, not passed to canonical recovery. Inspection RPCs/cleanup identity remain uninstalled and unregistered, so no claim of working inspection.

Production legacy grant retirement: exact 25 transfer and 9 cleanup grants in tw_identity catalog, scoped to old nonlogin roles; preconditions reject unexpected grants, active old login sessions, registered machines, enabled gates or seeded budgets. RESTRICT revokes only old grants; canonical owner grants preserved. Transactional permission guards, no application calls or separate post-migration verification. Does not revoke passwords, provider keys, stop external processes, or prove physical writer exclusion.

## Architecture

```mermaid
flowchart TD
 R[Private admission lease] --> G[Derived exact RPC and provider allowlists]
 G --> C[Canonical transfer client]
 G --> D[Read-only storage requests]
 I[Separate private inspection candidate] --> E[List-only provider evidence]
 E --> H[Retained hold, no deletion]
 L[Legacy direct SQL roles] -. EXECUTE retired .-> X[Disabled legacy storage path]
```

## Actual activation blocker

Current production lifecycle_preflight, require_multipart_ledger and require_staff_output_transfer require cleanup flags; destination_accepts_new_files and other canonical predicates also require reconciliation. No terminal proof and no operating cleanup worker. Do not set cleanup flags true or silently bypass these gates. A revised retained-capacity availability contract needs explicit scope for reservation cancellation/removal, indefinite charge and customer/operator expectations, with independent recovery/deletion controls. No automatic retry/release. Provider inventory, exclusive keys/writers, actual Auth hook session visibility, DO provisioning, budget/restore/resource readiness remain open. User requested finished-product testing; no runtime correctness claim, tests/builds/CI deferred.

## Implementation sequence

1. Reconcile actual fixed transport inventories and read admission; restrict candidate recovery to inspection only; retire legacy database grants (this increment).
2. Resolve cleanup availability semantics and remaining identity/operation contracts. Do not activate storage by removing denial checks or claiming cleanup available. Prepare inspection-only DB boundary if authorized.
3. Establish actual machine identity, private durable admission, destination/budget settings, exclusive provider credentials and restoration/resource limits.
4. Deploy only when prerequisites enforceable; finished-product testing and bug fixes as requested.

Migration: talaworks_13d10j_retire_legacy_storage_execute. Exact SQL: [sql/hosted-canonical-legacy-retirement-13d10j.sql](sql/hosted-canonical-legacy-retirement-13d10j.sql). No Google Drive, CI, builds, tests, verification after implementation, credentials, Worker deployment or user manual changes. This is partial runtime reconciliation, not finished product.
