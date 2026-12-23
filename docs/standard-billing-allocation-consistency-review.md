# Disposable sponsored group allocation consistency review
2026-12-13. [Backend CI 49106677397](https://github.com/georgekarlr/talaworks-backend/actions/runs/49106677397) at 7f1dc3a640c93a25562b6cd778e7249d6c282cb0 passed all three jobs, 513 Node tests per runtime and 87 native SQL sources including principal lock, Auth soft deletion and ban races. [Frontend CI 49106718550](https://github.com/georgekarlr/talaworks/actions/runs/49106718550) passed 178 tests.
## Goals / decisions / before and after
Before: private group allocation rows were immutable, but insertion did not advance the existing eligibility revision. After: append a disposable INSERT trigger to advance that revision, preserving immutable UPDATE/DELETE/TRUNCATE guards. A second synthetic unallocated group shares the same two staff. The allocation-first overlap must conflict even though the price and staff count would remain unchanged. This is not a consent, sponsorship withdrawal, reassignment, allocation management or entitlement implementation.
```mermaid
flowchart TD
 A[Synthetic group allocation insert] --> R[Private org revision]
 C[Concurrent invoice confirmation] --> R
 R --> E[Exact group and staff evidence]
 E --> X[Reject stale quote]
 E --> F[Fresh nonpayable quote with new group scope]
```
## Implementation steps
1. Preserve 87 exact source pins, add 88th scratch-only fixture, seed one unallocated group and its two existing staff grants. Verify ACLs and immutability guards; no new application grants.
2. Actual PG17 driver runs previous cases and new allocation insertion-first race with observed lock wait, conflict, fresh stale confirmation rejection, fresh quote with same staff and price but two sponsored groups. Verify exact historical evidence cardinalities, duplicate allocation rejection, immutable row update/delete rejection and unchanged revision after denied writes. Expected 21 quotes, 2 nonpayable invoices. No live access.
3. Automatic CI targets 513 Node tests/runtime, 96 Python tests and 88 native sources. New run pending. Frontend recovery journal hardening separate; no visible UI or user manual change.
## Limits
No lifecycle consent, withdrawal, transfer, multi-organization allocation concurrency, production runtime role, actual transport, durable authorized journal or D3 operational ledger. Existing account authorization remains fixture-only, and no payment, entitlement, migration or deployment is enabled.
