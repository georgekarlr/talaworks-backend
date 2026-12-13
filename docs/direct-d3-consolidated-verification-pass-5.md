# D3 consolidated verification — pass 5

## Goals and decisions
Audit the late D3 recovery and retirement transaction boundaries without enabling any capability, removing review-only constraints, changing credentials, connecting to a hosted database, or performing provider operations. Preserve the existing owner/operator split, immutable evidence history and separate storage/database capacity accounting. No UI changes.

## Specific cause, before and after
The effective recovery scope held the canonical owner organization/membership/principal and group rows under SHARE locks, but read the distinct operator's active membership and principal through an unlocked EXISTS predicate. Role and exact step were checked, yet a concurrent operator membership/principal change was not explicitly blocked by that predicate. The final candidate now locks the operator membership, principal and exact group grant with FOR SHARE before the role/step helper; group must be active. Require a non-null authenticated actor matching either the recorded owner or designated operator before resolving scope. Assignment changes already acquire the organization and group rows exclusively. These are transaction-local protections; not a guarantee across separate provider requests or proof of deadlock freedom.

## Accounting source audit
- Recovery approval and opens have immutable per-job or per-attempt unique identities; evidence foreign keys bind the original operator/session and operation digest. They do not release physical capacity.
- Removal evidence alone does not authorize capacity release. The terminal insert references the removal approval/spend identity; the terminal settlement trigger takes the storage budget lock, quota row and completion row, zeroes the remaining completion reserve and debits that exact hold from reserved database bytes in the same transaction. A failed debit raises and rolls back.
- Unspent retirement checks absence of dispatch, observation, publication, generation, recovery and legacy object claims, then writes an immutable retirement row and settles its remaining completion hold. Replay requires zero remaining hold; freeze triggers deny subsequent dispatch/observation/publication.
- Destination charge excludes terminal removal and unspent retirement only when the matching completion hold is zero. These are source findings, not a demonstration of actual trigger order, accounting correctness, race behavior or provider deletion.

## Architecture
```mermaid
flowchart LR
 A[Authenticated owner or operator] --> B[Shared storage budget lock]
 B --> C[Exact attempt and reservation]
 C --> D[Owner and operator membership and grant locks]
 D --> E[Sealed step authorization]
 E --> F[Immutable command or evidence record]
 F --> G[Terminal or unspent settlement only]
 G --> H[Completion hold and quota row in one transaction]
```

## Verification implementation
1. Inspect effective recovery scope and command/evidence relationships; add the operator row locks in the existing final retirement candidate (no new schema or grants).
2. Add source regression tests for lock/check ordering and quota settlement ordering.
3. Add tests/sql/hosted-d3-recovery-closed-regression.sql, a read-only local catalog probe. It refuses any database other than a dedicated local Unix-socket database named tw_d3_recovery_review under the postgres fixture identity. It checks disabled gates, validated review constraints, 12 protected ledger tables, their primary/foreign keys, RLS, effective role and PUBLIC access, immutable/review-only/quota trigger bindings, 18 private command functions and the terminal settlement trigger. It performs no application mutations. Do not run against live/hosted data.
4. Existing scripts/test-disposable-postgres.sh applies the older local fixture chain, not the hosted recovery chain. Keep it unchanged. Before applying any candidate in the new disposable clone, reconcile all earlier hosted prerequisites and bootstrap the synthetic catalog; no production credentials or copied tenant records. Run the closed probe only after the reviewed chain applies. The probe does not exercise positive command transitions.
5. Remaining separate isolated test work: synthetic two-tenant role denial and role revocation races; parallel approval/open/spend/recheck and terminal settlement replay; rollback on insufficient reserve; cross-ledger capacity contention; exact session mismatch and detached draft vs submitted attachment behavior; provider-independent fencing verification. No tests should require weakening production guards.

## Actual source-check results
Fetched six recovery/retirement candidate files at commit 82839f5f4fb1a2c9315242a2b377053ea1e23a0d and executed equivalent source assertions in the available JavaScript environment. The recovery lock/check ordering and both settlement ordering assertions passed. All 12 late ledger table definitions had RLS enablement, explicit PUBLIC revocation and a quota trigger declaration. This checks source text only: effective ACL inheritance, trigger execution, row-lock behavior, reserve arithmetic and the committed PostgreSQL probe remain untested. No database connection was opened.

## Limits
No local PostgreSQL server/client/initdb or Docker executable available. Node 22.16.0 remains below the backend pinned requirement. No PostgreSQL query, migration, database write, provider access, CI, build or deployment executed. New SQL probe and Node tests are not database-verified; full hosted dependency sequence and concurrency execution remain blocked. All review-only gates remain false. Existing UI and user manual unchanged.
