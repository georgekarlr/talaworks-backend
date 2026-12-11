# D3-aware completion reserve and retained-capacity candidate

## Goal and decision
Reconcile the existing D3-aware organization meter with the storage attempt and D2 case completion reserve logic. Keep the original 13D17 and D3 baseline unchanged. Extract only storage/accounting portions of historical 13D20B/C/D; no payment definitions, external grants, provisioning, provider operations, installer or hard-enforcement activation.

## Cause, before and after
The 55-table D3 baseline meters 48 relations, but its original trigger only tracks actual logical row bytes. The later draft adds private completion reserves for canonical transfer attempts and D2 cases, while its replacement trigger recognizes only 31 D2-era relations. Replaying it would reject D3 writes. The new separate candidate replaces the trigger using the exact 48-table allowlist, keeps the original attribution functions and row/truncate triggers, introduces two closed internal coordination tables and uses the historical reserve logic without billing dependencies. A hard database constraint prevents enforcement activation. The target catalog after this increment would have 58 tables: 55 baseline relations, one quota aggregate and two internal coordination tables. Only the original 48 tenant relations are logically metered; internal holds are not charged again as tenant content.

## General and specific logic
- The candidate is an alternative next step after the D3-aware baseline, never the original 38-table baseline or the historical combined payment scripts. It requires exact 56-table pre-state, postgres ownership/RLS, exact enabled accounting trigger inventory, all existing intake/workflow flags disabled, inactive retained-capacity policy, empty canonical attempt/dispatch ledgers and zero pre-existing reserve. A transaction locks the relevant tenant and control tables before replacement. Existing installed usage is not re-baselined.
- Existing unfinished D2 draft/submitted cases receive the historical conservative 32 KiB completion hold, excluding closed cases. New D2 drafts use the same historical hold. Canonical attempt reserves use the original bounded transfer geometry; dispatch, receipt and recovery bookkeeping can consume only the corresponding reserve. Publication releases remaining attempt bookkeeping reserve, not external object-storage charge. Unknown transfer outcomes are not treated as proof of termination.
- The original 13D20D retention guard now includes object identity as well as the reservation reference. It preserves attempted reservation capacity; no deletion, cleanup worker, recovery activation or inferred provider absence. Do not install old D2-only trigger replacements over the D3-aware version.
- All D3 workflow rows remain metered for actual logical bytes. D3 application/visit/submission lifecycle completion reserves and workflow-specific attachment transfer accounting are not defined by this D2 reserve extension. They require separate reconciliation. Hard quota enforcement is explicitly forbidden by the candidate constraint.
- Initial reserved totals must equal the two private hold tables. No change to confirmed allowance, subscription status or owner projection contract.

## Architecture
```mermaid
flowchart LR
 D[D2 and D3 tenant rows] --> M[Shared logical-byte meter]
 A[Canonical attempt lifecycle] --> H[Private attempt completion hold]
 C[D2 case lifecycle] --> J[Private case completion hold]
 H --> M
 J --> M
 M --> Q[Organization used / reserved aggregate]
 Q --> U[Existing owner-only capacity projection]
```

## Implementation sequence
1. Preserve the 55-table baseline and inspect the historical reserve definitions.
2. Add a single source-only candidate with exact preflight, two private reserve tables, backfill, 48-relation accounting function, conservative retention guard and explicit hard-off constraint.
3. Reconcile source ordering with the existing cancellation-only candidate and remaining closed canonical role prerequisites. Do not run mixed payment migrations or duplicate completion tables.
4. Define D3 workflow lifecycle reserve semantics, verify parent attribution and deletion ordering, and reconcile the workflow attachment ownership/transfer ledger. Keep enforcement off. Complete remaining application implementation before consolidated testing.
5. At the later approved integration checkpoint, review the actual catalog and all source prerequisites before any installation. No source candidate is a claim of installed behavior.

## UI and manual
Reuse the existing owner-only Capacity & Billing card; it already understands used and reserved bytes and a missing confirmed allowance. No new UI, filename display or guide change.

## Limitations
No tests, CI, build, database access, migrations, privilege changes, deployment or provider I/O initiated. The historical D2 reserve and audit release semantics, reserve bounds, SQL type/runtime compatibility, parent lookup behavior, existing function ownership and all inactive role assumptions remain unverified. No concrete D3 completion-hold implementation or end-to-end capacity enforcement is claimed. The initial preflight intentionally blocks nonempty canonical attempt ledgers and existing holds; a different migration would be required for such a catalog.
