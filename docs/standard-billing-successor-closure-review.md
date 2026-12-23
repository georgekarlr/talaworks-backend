# Disposable terminal successor closure
2026-12-13. Baseline [backend CI 49121622294](https://github.com/georgekarlr/talaworks-backend/actions/runs/49121622294) passed 525 Node tests per runtime, 108 Python tests and 94 native sources, including observed successor invoice contention. [Frontend CI 49121387980](https://github.com/georgekarlr/talaworks/actions/runs/49121387980) passed 207 tests.
## Goals, cause, before and after
Before: both successor drafts committed, but no immutable terminal completion. After: same-session explicit closure binds the exact committed successor quote/invoice and original predecessor, appends one terminal marker, increments the revision once, and closes all four successor write wrappers. Historical reads remain independently authorized. No third cycle, payment or release authorization.
```mermaid
flowchart TD
 P[Closed predecessor] --> Q[Successor quote]
 Q --> I[Successor invoice]
 I --> C[Exact closure under revision lock]
 C --> H[Immutable read-only completion]
 C --> D[Deny further successor writes]
```
## Implementation
1. Append pinned 95th scratch-only fixture (c1b7db0cc87aafe50dddebc5b1a71cac9495a690); retain all 94 original sources. Private RLS table, immutable triggers, exact payer/session, existing revision lock, separate load and explicit close. Guard all successor writes using the same revision and preserve all prior ACLs.
2. Adapter uses exact parameterized wrappers and validates both journal projections within one serializable transaction before accepting a closure marker. Unknown outcomes are not retried. Frontend pure completion history reuses exact predecessor and successor invoice models; no UI or manual changes.
3. Add independent --successor-closure mode; verify cancellation rollback, concurrent closes with actual lock wait, lost acknowledgment, one revision increment, wrong scope, immutable history, post-close write denial and deleted-session denial. Expected 528 Node tests/runtime, 110 Python tests, 95 native sources; new CI evidence required.
4. Remain inactive: no production DB, provider calls, deployment, serving transport, payment or entitlement. Next design decision is authorized read-only discovery/history and explicit commands in the existing interface, not unlimited journal rotation.
