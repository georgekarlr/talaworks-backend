# D3-aware organization accounting baseline — stage-1

## Goal and decision
Reconcile the logical row accounting inventory with the full workflow product, not just the earlier D2 snapshot. Retain the original 13D17 file unchanged; add a separate source-only alternative baseline for a complete, previously unmetered schema. No installer, live migration, subscription changes, activation or intermediate testing.

## Specific cause and before / after
13D17 expects exactly 38 ordinary RLS-protected tables in tw_identity. The existing stage-1 D3 workflow source adds 17 tenant tables across its foundation, publication, lifecycle, transition, step-access, attachment-ownership and attachment-reservation definitions. The previous preflight correctly rejects a full D3 catalog; simply loosening the inventory would silently omit tenant usage. The new alternative expects exactly 55 tables before the quota table is created. It meters the original 31 organization-attributed relations and all 17 D3 relations (48 total). The seven original global/control relations remain excluded. It preserves the original strict ownership/RLS guard, revokes, row measurement and inactive allowance defaults.

## Specific attribution
- Direct org_id (15): workflow_admissions, workflow_applications, workflow_attachment_reservations, workflow_chat_entries, workflow_forms, workflow_owner_deletions, workflow_route_acceptances, workflow_routes, workflow_step_assignments, workflow_step_instances, workflow_steps, workflow_submission_units, workflow_transition_receipts, workflow_versions, workflow_visits. These tables carry organization scope in their existing D3 definitions.
- workflow_optional_closures: resolve the existing composite (visit_id, submission_id) reference to workflow_submission_units.
- workflow_attachment_reservation_receipts: resolve reservation_id to workflow_attachment_reservations.
- No unresolved tenant row is treated as global usage. Existing scope movement rejection and row/truncate accounting protections apply to all 17 additional relations.
- Preserve the exact original baseline source for deployments with the older 38-table snapshot. This alternative is not an incremental migration for an installed quota table. No duplicate triggers or baseline scans.

## Architecture
```mermaid
flowchart LR
 D[D2 + canonical ledger] --> Q[Logical row accounting]
 W[D3 workflow tables] --> Q
 Q --> O[Organization aggregate]
 O --> P[Existing owner-only detail projection]
 P --> U[Existing capacity card]
```

## Implementation sequence
1. Inspect existing stage-1 D3 table definitions and original quota inventory; preserve historical source.
2. Add the 55-table alternative, including the write-excluding locks, explicit tenant attribution, initial baseline union, trigger allowlist and per-table row/truncate triggers.
3. Reconcile the canonical ledger's historical role and registry assumptions, D2/D3 gate ordering, owner/RLS prerequisites, and actual database catalog before selecting a baseline. The strict preflight remains intentionally closed; it must not be bypassed.
4. Reconcile completion reserve accounting and retained-capacity trigger changes separately. They depend on other later schema definitions; do not replay the old 13D20D accounting function over this D3-aware version. Keep hard enforcement disabled pending complete lifecycle integration. The existing owner projection remains optional until the selected compatible baseline is installed.
5. Finish product source integration, then consolidated testing and correction.

## UI and limitations
Reuse the existing owner capacity card and guide; no change to UI or filename exposure. No tests, builds, CI, database access, migrations, privilege changes or deployments performed. The 55-table inventory is derived from source definitions, not an observed installed catalog. Existing indirect parent lookup behavior during deletes, D3 lifecycle accounting and compatibility of historical private roles remain unverified. This alternative must not be combined with the original quota baseline.
