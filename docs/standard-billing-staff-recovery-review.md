# Staff-grant concurrency and read-only request reconciliation (disposable review)
2026-12-13. Baseline [backend CI 49104464105](https://github.com/georgekarlr/talaworks-backend/actions/runs/49104464105) 513 Node tests/runtime, 88 Python tests, 84 SQL sources; [frontend CI 49104214875](https://github.com/georgekarlr/talaworks/actions/runs/49104214875) 168 tests.
## Goals / decisions / before and after
Previously organization locks do not force an already-taken serializable snapshot to see newly inserted staff grants. The disposable candidate adds a revision row per fixture organization; group-grant INSERT/UPDATE/DELETE increments the row within the same transaction, and scoped billing locks the revision row before reading staff. In the writer-first race a stale snapshot must conflict; fresh confirmation rejects changed scope. This is only group_grants mutation coverage, not all membership, group, allocation or Auth eligibility changes. No hosted migration. Read-only historical request lookup uses exact original command and current payer/session verification. A missing row means not-observed (nonterminal); committed draft ID is historical, not a valid/ready quote or payable invoice. No command is dispatched during reconciliation.
```mermaid
flowchart TD
 A[Scoped synthetic command] --> B[Session and payer locks]
 B --> C[Organization revision row]
 D[Group grant mutation] --> C
 C --> E[Existing private draft engine]
 B --> F[Read-only exact request lookup]
 F --> G[Committed draft reference or not-observed]
```
## Implementation steps
1. Preserve 84 pinned sources; append 85th scratch-only setup, private RLS revision table, trigger and read-only wrapper. Verify direct fixture ACL closed. No production permissions.
2. Extend fixed driver mode; actual staff insertion-first race observes lock wait, expects serialization conflict, fresh rejection, staff count 3 on a new quote; remove test grant. Session deletion-first invoice race then denies confirmation and fresh replay. Independent baseline runs preserved. Group-grant deletion and update trigger paths installed but not concurrently verified.
3. Read-only fixture adapter strict projection, exact parameter matching, missing/committed status, reject changed quantities and mismatched session. Check no additional drafts. Recovery lookup remains available only while current payer/session authorized. The lookup is not a durable client storage system.
4. Frontend review-only recovery checkpoint model; no browser storage or network dispatch, current UI and manual unchanged. Expected 90 Python tests, 85 SQL sources, 513 Node tests/runtime before additional projection tests; native CI pending. Remaining: broader eligibility mutation coverage, durable authorized request journal, production runtime role and transport, D3 operational ledger. No deployment, payment or capacity activation.

## Verified results and CI automation
[Backend CI 49105703127](https://github.com/georgekarlr/talaworks-backend/actions/runs/49105703127) at ccaa7a971f792618b0aa46f997f6feda125361b8 passed 513 Node tests per runtime, 90 Python tests and all 85 native sources, including staff-addition-first lock contention, stale confirmation rejection, updated staff count, invoice session-deletion-first, and read-only historical recovery. [Frontend CI 49105473881](https://github.com/georgekarlr/talaworks/actions/runs/49105473881) at d57b1e882f9ac95ccd574dbbc4fc8c43fb3e680d passed 172 tests. CI now automatically triggers on pushes only to the existing D3 backend development branch; retain manual dispatch, existing read-only permissions, pinned actions, bounded jobs, offline test execution, isolated disposable cluster and branch-specific cancellation. No automatic merge, deploy, production migration or activation. The workflow change itself requires a fresh push-triggered verification. Existing UI/user manual unaffected. Automatic CI uses runner minutes on each eligible push.
