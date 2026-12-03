# D3.6 global object identity — review design

Status: design and diagnostic only. Do not install a registry, change canonical SQL or enable attachment admission before the supported full backend and disposable PostgreSQL baseline has passed.

## Goal and current cause

The three reservation ledgers allocate object_id independently. Each has its own unique constraint. The D3 ownership guard also checks legacy applicant and output rows before insertion, but that check does not establish a symmetric, concurrent, global invariant. Destination locks protect a shared quota for a destination; they do not prevent the same object identifier being introduced in different destinations. Random UUID generation is not a substitute for a database uniqueness constraint.

Before: independent table uniqueness, forward D3 collision check, shared charge calculation.
After (proposed): one private immutable allocation registry with a global object UUID primary key and unique (ledger kind, reservation UUID), with destination UUID pinned to that allocation. All three writers must participate in the same transaction, including historical released rows. Multipart sessions, attempts, receipts and committed attachment references reuse the allocated identifier and do not create new allocations.

## Diagnostic delivered now

The read-only aggregate query in tests/sql/workflow-object-identity-audit.sql unions all three ledgers without filtering released legacy reservations. It reports reservation count, distinct object count, duplicate object groups, cross-ledger groups, cross-destination groups and groups containing released rows. A group spanning three ledgers counts once per applicable category. Categories overlap and are not additive. No IDs, filenames, digests, generation markers or provider details are projected.

The disposable workflow race driver calls the query after its mixed-ledger and forward-conflict scenarios, fails on malformed or empty results, unequal counts or any collision category, and reports only a generic failure. This is an inventory observation, not a concurrency guarantee or permission boundary. The query assumes the existing non-null object and destination columns; no new privileges. Do not point the fixture runner at a live database.

## Proposed architecture and decisions

    Canonical authorized reserve command (D2 applicant | D2 output | D3)
       -> existing scope and destination locks + quota checks
       -> insert reservation
       -> same-transaction global identity registration (unique index)
       -> receipt / canonical accounting
    Transfer / multipart / commit / cleanup
       -> reuse exact allocation and destination
       -> release charge only after the existing verified rule
       -> preserve identity; never reallocate an old object ID

Use a private table under tw_identity with RLS enabled, no application/service grants, no public RPC. Proposed keys: object_id UUID primary key; ledger_kind constrained to applicant/output/workflow; reservation_id UUID not null; destination_id UUID not null; unique (ledger_kind, reservation_id). Avoid storing an applicant ID, filename, original name, hash, provider generation, or secret in the identity registry. Retention of opaque historical allocation coordinates needs an explicit privacy/deletion review before operational enablement.

Use a shared owner-controlled trigger helper for actual successful inserts, preferably AFTER INSERT so a skipped INSERT ON CONFLICT DO NOTHING cannot leave a registry entry for a nonexistent reservation. Bind the ledger kind via controlled trigger registration; never accept a caller-provided kind. Registration must be atomic with the source insert and fail on a conflicting global UUID, even if the destination differs. Do not silently merge, reassign, or retry collisions. Preserve the existing D3 conflict contract where required; normalize only known registry uniqueness violations, not arbitrary database errors. Review exact FK/trigger design and lock order with the existing functions; registry writes must not acquire parent locks in reverse order. Reservation identity coordinates (including reservation ID, destination ID and object ID) must not be mutable; other lifecycle fields retain their existing controlled updates. Protect the registry itself from ordinary update/delete. Historical allocation is independent from released_at. Any future authorized retention/deletion path needs an explicit design that preserves non-reuse without retaining unrelated personal data. Existing disposable fixtures that directly delete synthetic reservation rows must be reviewed and adapted; do not weaken runtime guards merely to make fixtures pass.

## Implementation sequence and acceptance gates

1. Obtain complete checkout on supported Node and PostgreSQL 16 disposable environment, run baseline unit/type/SQL/TLS/concurrency checks and correct failures. Do not use CI.
2. Run aggregate audit against the disposable baseline and test clone. Review inventory counts; if collisions exist, stop. Do not discard, rename, regenerate, or rebind objects to make the audit pass.
3. Draft candidate registry migration with all three sources in a quiescent disposable clone, write-blocking locks across all ledgers during audit/backfill/trigger installation, transactional all-or-nothing backfill including released rows, exact inventory parity check, no silent conflict suppression. Review lock order and migration rollback on preexisting conflict. No live execution.
4. Add private symmetric registration and immutable identity guards for all three ledgers. Confirm no orphan after rollback or skipped insert; ordinary reserve replay must not allocate a new ID. Confirm updates for claim, commit, release and multipart remain compatible.
5. Run real independent-session tests using the existing observed-lock harness. Exercise each pair of ledgers in both directions, same destination and distinct destinations with independent organization/group scopes so a parent lock cannot mask the unique-index check. Force the same synthetic UUID only in fixture-owned inserts, never add a caller-controlled object ID to application APIs. Verify exactly one durable allocation/row for concurrent collision, no loser charge/receipt/audit, and proper handling if the first transaction rolls back. Test released historical IDs, different objects in concurrent transactions, identity mutation and registry write denials, backfill failure/rollback, and skipped insert and transaction rollback.
6. Repeat full baseline, cross-ledger quota, TLS/service-denial and multipart/cleanup regression. Reconcile row-to-registry completeness including historical rows and receipt/transfer references. Only then review canonical SQL revision headroom, publication and durable D3 transfer/commit/recovery changes; separate real provider verification remains mandatory.

## UI and manual

No new UI; adapt the existing slate design if a later user-facing state is required. Keep attachment labels anonymous, do not expose storage identifiers or the diagnostic. No user manual change because the current public application is unaffected. Keep advanced and destination-bound admission default-off.
