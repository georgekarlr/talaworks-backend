# 13D10K — inactive retention policy and inspection-only boundary

2026-12-10. Supabase acknowledged production migration. Previous commit 43ae3bc9ef1cebed0a98755126f6e2630b6d2344. No post-install verification.

## Goals, decisions and before/after

Install unseeded explicit retained-capacity policy and inspector-only ledger/functions, permanent attempted reservation release/delete fence. Existing lifecycle/new-file availability guards are NOT modified in this migration: catalog output parsing failed during preparation of guard rewrites, so the narrower migration was selected. No mode or budget seeds, actual job, machine account, external execution, provider access, deletion/release or feature gates. Existing UI design, filename privacy and manual unchanged.

## General and specific logic

Readiness predicate is separate from cleanup availability; requires explicit policy acknowledgment and enabled row, global and destination budgets, verified enabled destination, and all cleanup flags off. No operational grants; not yet connected to six existing new-file guard functions. Unresolved and published v2 attempts retain the physical reservation charge. Never-claimed cancellation remains subject to existing domain rules; no expiration-based release. Administrative restore/DDL and provider exclusivity require separate controls.

Inspection job has one attempt and exact unresolved operation, distinct operator/approver, exact session/destination/fingerprint, 5-minute lifetime, unique assertion and immutable evidence. Administrator-only job insertion. Nonlogin cleanup owner has restricted reads, budget lock, freeze and evidence-only update. Exact original machine authorization precedes use of canonical live actor validation; JWT context restored. Freeze is permanent, never permits resume or release. Positive observation is not remote terminal evidence. Actual approval authority, independent live approver authorization and job provisioning are not yet established. Guard is hard-denied and public invokers have no caller EXECUTE. No direct Auth-table grants. Temporary membership restored.

## Architecture

```mermaid
flowchart TD
 P[Unseeded retention policy] -. future guard integration .-> B[Bounded availability]
 R[Canonical attempt] --> H[Permanent charge fence]
 J[Administrator-provisioned inspection job] --> F[Freeze unresolved attempt]
 F --> E[Positive evidence only]
 E --> H
```

## Cause and solution

Cleanup availability is conflated with upload availability. Establish separate explicit retention policy and charge fence now; reconcile existing guard predicates separately. Old recovery draft includes deletion and direct Auth reads; replace with inspection-only definitions using current actor boundary.

## Step-by-step

1. Install inactive policy, retention triggers, inspection-only schema and endpoints (this increment).
2. Reconcile require_file_lifecycle, destination_accepts_new_files, require_multipart_ledger, require_staff_output_transfer, bind_manifest and lifecycle_preflight with separate retained mode; keep all removal/destructive cleanup gates off. Resolve remaining canonical and runtime contracts, operator/approver authority and actual Auth issuance compatibility.
3. Establish private durable admission, real budgets/destinations, exclusive provider credentials, restore/resource controls and explicit operating-mode acceptance. Activate only once enforceable.
4. Deploy frontend/backend, update manual for changed workflow, then finished-product testing and bug fixes.

No Google Drive, CI, tests, builds, post-migration verification, credentials, deployment or user manual changes. Partial phase: mode not operational.
