# Disposable staff eligibility concurrency review
2026-12-13. Baseline: automatic [CI 49105965979](https://github.com/georgekarlr/talaworks-backend/actions/runs/49105965979) at dc6ecc69dcd518dfb6302c94003e926ba705f64e passed 513 Node tests per runtime, 90 Python tests and the 85-source connected driver checkpoint. Frontend 172/172 previously verified. Push-triggered CI already works.
## Goal and decisions
Before: group-grant revision fence installed, insertion-first tested; removal/replacement and membership/group status changes not yet tested. After: extend the same scratch-only organization revision fence with triggers for membership status and group status changes. An already-taken serializable snapshot cannot safely use only an organization row lock. Locking the modified revision row detects intervening changes; fresh confirmation checks exact staff/group sets and archived allocation denial. No new application grants or production migrations. Same-count staff replacement must reject stale confirmation even if totals match.
```mermaid
flowchart TD
 A[Group grant insert / delete / replacement] --> R[Private org revision]
 M[Membership status update] --> R
 G[Group status update] --> R
 B[Scoped billing confirmation] --> R
 R --> S[Fresh staff and group scope]
 S --> V[Exact comparison with quote evidence]
 V --> N[Nonpayable draft or deny]
```
## Implementation steps
1. Preserve 85-source prefix, add exact-pinned 86th fixture with scratch guard, two status-specific triggers, explicit closed-ACL verification. Existing 85 mode remains independent.
2. Connected native driver exercises four fixed mutation-first races: staff removal, same-count replacement via grant update, staff membership revocation, sponsored group archival. For each observe actual lock contention, require serialization conflict, fresh stale confirmation denial, unchanged invoice count, revision increment, fresh quantity/price or archive rejection. Restore only synthetic data between cases. Verify total 13 quote drafts, 2 invoice drafts, no activation, isolated cleanup. All are provisional until fresh CI.
3. Frontend recovery model remains inactive; complementary recovery journal review only, no new visible UI. Reuse existing design and manual unchanged. No production connection or payment.
## Limits
Does not fence principal state, Auth eligibility/time changes, group allocation lifecycle, all mutation orderings, or direct/hosted writer behavior. No production-grade execution role, actual API, durable authorized recovery service, D3 operational ledger or deployment. Expected 513 Node tests/runtime, 92 Python tests, 86 fixed SQL sources plus native connected races. Automatic CI runs on branch push; inspect logs before marking verified.
