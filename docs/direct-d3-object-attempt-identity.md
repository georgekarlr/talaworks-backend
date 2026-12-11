# D3 object identity and attempt ledger foundation

## Goal and decision
Extend one existing global object registry to a third reservation kind, workflow, without rewriting D2's generated columns, ownership function, or attempt foreign keys. Add a closed, independent append-only D3 attempt identity table. Do not authorize dispatch, provider operations, credential access, or publication. Keep the hard-off capacity constraint.

## Specific cause and before / after
The D2 registry allows only applicant/output; D3's earlier collision guard checks existing D2 rows when a workflow reservation is created, but is not a symmetric database uniqueness constraint. A common primary key closes that gap. The source candidate extends the registry check, backfills exact historical D3 reservations under locks, and registers future workflow reservation inserts in the same transaction. The old registry slot_id column is a kind-scoped field key: D3 stores its actual field UUID; D2 retains its slot UUID. There is no synthetic D2 submission or D2 attempt. One independent attempt identity can reference only an exact D3 reservation, its committed reservation receipt, the original applicant and the shared registry row.

## Architecture
```mermaid
flowchart LR
 A[D2 applicant reservation] --> R[Shared object identity registry]
 B[D2 output reservation] --> R
 W[D3 workflow reservation] --> R
 R --> D[Existing D2 attempt ledger]
 R --> I[Closed D3 attempt identity ledger]
 I --> Q[Existing logical byte meter]
 I -. future admission and observation .-> P[Future verified publication]
```

## General and specific logic
- Exact 60-table inactive pre-state, ownership/RLS, hard-off constraint, registry immutability and existing meter required. Refuse collision or incomplete D2 identity mapping; never merge, rename, or reassign history. Existing registry and D2 attempt keys remain untouched.
- The new workflow-only AFTER INSERT trigger uses the existing postgres table owner's authority with exact trigger context; no new grants and no changes to historical insert-only D2 registry role. This ownership choice is a proposed source design; review actual catalog and ACLs before installation. Existing workflow ownership guard still prohibits update/delete; the shared registry rejects concurrent cross-domain collisions through its primary key.
- Attempt identity records are immutable and closed to external callers. Composite foreign keys bind organization, original applicant, destination, object, field and receipt. Actor/session, state/revision, expiry, authorization and distributed admission still require future private claim logic. The table is deliberately empty and cannot by itself establish a claim or successful upload.
- Existing D3 reservations retain their destination capacity charge. Registry backfill contributes to existing logical registry metering. Extend the same organization scope and accounting trigger to the new attempt table; preserve D2/D3 completion hold logic. Target catalog 61 tables, 49 metered tenant relations, four reserve tables. No additional transfer completion reserve or provider accounting inferred.

## Implementation sequence
1. Review existing registry, workflow ownership, receipt and accounting definitions.
2. Add inactive atomic schema candidate, shared uniqueness, workflow registration/backfill and closed independent attempt identity table.
3. Define the remaining D3-only durable admission, dispatch/positive observation and publication record contracts; do not reuse D2 submission or provider identifiers as proof. Reconcile shared capacity and recovery policies and the sealed-version destination-binding prerequisite.
4. Add logical metering and completion reserves for any future durable relations before considering enforcement. Reconcile installed catalog and role/trigger definitions and parent deletion semantics at a later approved checkpoint.
5. Complete remaining product source, then consolidated verification and fixes.

## UI and limitations
Existing workflow attachment UI and manual remain unchanged. No new filename exposure. No tests, CI, builds, database access, migration, grants, provider operations or deployment initiated. This is unexecuted candidate SQL, not verified database behavior. In particular the historical check-constraint name, owner privileges, existing trigger/RLS inventory, registry backfill and lock ordering require actual catalog reconciliation. Cross-domain object identity is specified, not live. D3 claim/admission, dispatch, observation, recovery and atomic publication remain unfinished.
