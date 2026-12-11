# D3 workflow lifecycle reserve candidate

## Goals and decisions
Add separate visit and submission-unit completion holds to the existing inactive D3 accounting architecture, without treating a workflow attachment reservation as a canonical D2 binary attempt. Preserve the existing 48-table logical meter and previous two reserve tables. Select a provisional 32 KiB hold per visit and per unfinished unit, reusing the D2 planning value; this is an unmeasured estimate, not a guarantee of completion or an entitlement. Enforcement remains explicitly disabled.

## Cause / before and after
Before: D3 actual logical bytes were attributed, but only D2 cases and canonical attempts had completion holds. After: two private D3 coordination tables and a separate AFTER trigger account for lifecycle-specific holds in the same organization aggregate. Existing uncompleted visits and units are backfilled; new active visits and unfinished units acquire independent holds. The original meter remains the only used_bytes writer. No duplicate charge for coordination rows. Target source catalog: 60 tables after this step, 48 metered tenant relations, four reserve tables.

## General and specific logic
- Reserve per visit and unit, not per application: group transfer creates a distinct visit, and additional submissions have independent lifecycles.
- Consume positive logical growth only for the identified unit's submission/acceptance/cancellation state transition, exact optional closure or corresponding official submission event, or the visit's step/state/official status/transition records. Ordinary draft saves, new requests, user messages, configuration changes and attachment reservation metadata do not consume completion holds.
- Release remaining unit hold only on accepted official event or cancellation with matching closure. Release remaining visit hold only on the recorded terminal transition receipt. No release on expiry, disconnect, owner deletion request or presumed completion. Prior terminal histories without hold rows remain unchanged. Missing hold rows are not proof of completion.
- Workflow attachment reservation/receipt rows remain covered by the actual logical meter. Existing D3 reservation ownership, binding and revision rules are unchanged. No D3 binary transfer operation, object ledger linkage, removal or provider capacity release is implemented here.
- Exact inactive 58-table pre-state, existing reserve aggregate consistency, RLS/ownership guards, hard-off constraint and transaction locks are prerequisites. The two new reserve tables are internal coordination metadata with revoked direct access. Organization row lock serializes aggregate changes. No provider calls or new permissions.

## Architecture
```mermaid
flowchart LR
 V[Workflow visit] --> VH[Visit completion hold]
 U[Submission unit] --> UH[Unit completion hold]
 A[Workflow attachment metadata] --> M[Existing logical byte meter]
 VH --> Q[Organization reserved bytes]
 UH --> Q
 M --> Q2[Organization used bytes]
 Q --> P[Existing owner-only capacity API]
 Q2 --> P
```

## Implementation sequence
1. Inspect D3 visit, submission, transition, chat and reservation definitions.
2. Add source-only separate lifecycle reserve candidate after the existing D3 completion-reserve candidate, including private tables, initial backfill and aggregate check.
3. Extend future canonical storage design to workflow attachment ownership, distinct attempt identity and verified publication. No reuse of D2 submission IDs or inference of provider state.
4. Reconcile historical role prerequisites and D3 parent deletion ordering, lifecycle/audit event ordering, reserve sizing and possible exhausted/missing holds before any enforcement review. The current candidate intentionally forbids hard enforcement. Preserve existing UI and guide.
5. Complete remaining frontend/backend functionality before final consolidated verification.

## UI and limitations
Existing Capacity & Billing card already represents used and reserved values. No UI, filename exposure or manual change. No tests, builds, CI, migrations, database access, deployments or provider operations performed. This is unexecuted source, not observed database behavior. The provisional reserve sizes, trigger order, locks, parent constraints, event semantics and installed schema remain unverified. Workflow attachment binary integration and actual capacity enforcement remain unfinished.
