# Disposable successor cycle quotation
2026-12-13. [Backend CI 49112711079](https://github.com/georgekarlr/talaworks-backend/actions/runs/49112711079) passed 519 Node tests/runtime, 104 Python tests, 92 sources and both closure lock orderings. [Frontend CI 49112785063](https://github.com/georgekarlr/talaworks/actions/runs/49112785063) passed 198 tests.
## Goals / decisions / before and after
Before: the completed account cycle cannot be reused. After: a separately identified append-only successor quotation reservation references exact predecessor quote/invoice evidence, original payer/session, and a fresh request. One successor per account is deliberately bounded. No reopen, predecessor overwrite, successor invoice, arbitrary chain, production transport or payment.
```mermaid
flowchart TD
 A[Immutable closed predecessor] --> B[Explicit successor reservation]
 B --> C[Same session and exact predecessor]
 C --> D[Separate cycle ID and fresh request]
 D --> E[Nonpayable synthetic quotation review]
 E --> F[Historical reconciliation]
 A --> G[Predecessor remains closed]
```
## Implementation steps
1. Preserve 92 pins, append 93rd guarded fixture. Private RLS successor table, immutable triggers, current payer/session, exact closure pair, request collision rejection, org revision advancement and share lock. Owner-internal helper and restricted wrappers only; no restoration of unbound execution.
2. Extend fixture adapter and driver: reject preclosure reservation, changed predecessor, old request, missing/alternate cycle, changed request, cancellation rollback, lost reservation and execution acknowledgment, exact replay, two quote/evidence rows, one predecessor invoice, closed old writes, no successor invoice, immutable record and deleted-session denial. Existing 92 mode independent.
3. Frontend pure restore binds the requested successor cycle identity and both predecessor draft references to accepted closure evidence and current selection. Existing UI/manual unchanged.
4. Expected 519 Node tests/runtime, 106 Python tests, 93 native sources. Fresh CI required.
## Limits
Only one successor quote, no second invoice/closure, arbitrary cycles, concurrency-specific successor tests, cross-session transfer, abandonment/rotation retention policy, production runtime or actual storage/serving integration. No production migrations, deployments, payments, capability activation or D3 operational acceptance.

## Concurrent successor follow-up
[Backend CI 49114034032](https://github.com/georgekarlr/talaworks-backend/actions/runs/49114034032) verified all 93 sources, 519 Node tests/runtime, 106 Python tests and separate successor quotation; [frontend CI 49114087768](https://github.com/georgekarlr/talaworks/actions/runs/49114087768) passed 201 tests. Existing 93-source mode now holds the winning reservation before commit, observes a competing different cycle/request waiting on a real PostgreSQL lock, commits with lost acknowledgment and requires conflict plus one revision increment and one reservation. After the existing cancellation rollback, hold the winning exact quotation before commit, observe competing exact quotation waiting, commit with lost acknowledgment and require conflict, one new quote/evidence pair, exact fresh replay and unchanged predecessor. Extend backend projection to reject either predecessor draft reference as a successor draft; add three adapter unit tests for parameterization, conflict/no automatic retry and strict projection. Expected 522 Node tests/runtime, 106 Python tests and 93 pinned SQL sources. New native race checks pending CI. No SQL changes, successor invoice, production integration or manual changes.
