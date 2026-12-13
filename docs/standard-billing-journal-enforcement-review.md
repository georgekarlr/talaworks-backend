# Disposable exact reservation enforcement review
2026-12-13. [Backend 89-source CI](https://github.com/georgekarlr/talaworks-backend/actions/runs/49109387194) at 3669e84e669d7bd9893b25c5e489e5218ff0791e passed all jobs (513 Node tests/runtime, 98 Python tests, 89 sources and durable reservation recovery). [Frontend CI](https://github.com/georgekarlr/talaworks/actions/runs/49109449430) passed 185 tests.
## Goals and decisions
Before: the immutable journal records the original request, but unbound draft creation remains separately available. After: an independent scratch-only mode installs a quotation wrapper which checks current canonical payer, session, exact stored command and request identity in the same serializable transaction before calling the reviewed quote engine. Revoke restricted fixture execution of original quote and invoice wrappers; only owner-internal call remains. Invoice is intentionally closed in this experiment. No extra Auth permissions, no serving route, no production grants. Preserve earlier 89-source mode for all historical regressions.
```mermaid
flowchart TD
 A[Committed immutable reservation] --> B[Current session and payer verification]
 C[Exact synthetic review request] --> B
 B --> D[Match stored command under transaction lock]
 D --> E[Existing nonpayable quote engine]
 D --> X[Reject mismatch or absence]
 E --> F[Commit or rollback]
 F --> G[Read-only historical recovery]
```
## Implementation
1. Append exact pinned 90th fixture, guard empty scratch journal/drafts, restrict grants and verify no unbound write path for the NOLOGIN fixture role.
2. Extend injected fixture adapter with journalQuote and existing precommit projection; independent driver mode uses existing service and bound transaction port. Test missing reservation, unbound wrapper, changed request, quantities, interval, contract, mismatched session; no draft. Cancel after insert and verify rollback, simulate lost post-COMMIT acknowledgment, reconcile, exact replay one committed quote and one evidence row. Deny invoice and deleted session. No gate or workflow activation.
3. Preserve previous independent runs and test source pin/budget. Expected 513 Node tests/runtime, 100 Python tests and 90 sources plus connected enforcement regression. Automatic CI pending. 
4. Frontend reservation flow remains an inactive pure model, with distinction between initial reservation acknowledgment and recovery-only evidence. Existing design and manual unchanged.
## Limitations
One slot per account, quote only, no rotation/retention or cross-session recovery. Exact replay is backend idempotency, not permission to auto-submit after reload. No actual browser transport, production runtime role, payment, migration, deployment or D3 operational acceptance. No claim of verified new behavior before CI.

## CI repair (2026-12-13)
[CI 49110319511](https://github.com/georgekarlr/talaworks-backend/actions/runs/49110319511) at dbd85a483654ff3c1e814fedf95fbb3e678ca3ac: both Node jobs passed 513/513 and Python harness passed 100 tests, but native driver parsing failed before the 90-source enforcement run. Cause: replacement-string expansion of a dollar-sign/apostrophe sequence inside the new gate SQL duplicated the previous main body inside the string. Reconstructed from the verified 89-source driver with literal insertion; checked one entry point and one observer connection initialization. Added syntax-only preflight for driver and adapter inside the same isolated CI container, before database execution. No SQL pins, authorization rules or frontend changes. [Frontend CI 49110389455](https://github.com/georgekarlr/talaworks/actions/runs/49110389455) passed 189/189. The 90-source checkpoint remains unverified until the automatic repair run completes. Invoice enforcement and journal lifecycle deliberately deferred rather than stacking changes on a failed baseline.
