# Disposable successor invoice review
2026-12-13. Baseline [backend CI 49117629588](https://github.com/georgekarlr/talaworks-backend/actions/runs/49117629588) passed 522 Node tests/runtime, 106 Python tests and 93 native sources with actual successor reservation/quotation lock waits. [Frontend CI 49121387980](https://github.com/georgekarlr/talaworks/actions/runs/49121387980) passed the inactive successor invoice evidence increment.
## Goal and decision / cause / before and after
Before: a separate successor quotation may be committed, but the original invoice journal is permanently closed. After: append an immutable, same-session successor invoice slot bound to the exact committed successor quotation and independently derived contract. Preserve the closed predecessor and existing 93-source checkpoint. Explicit confirmation, fresh request, current payer and current staff scope, revision fencing, and exact execution. No payability, settlement, successor closure, general cycle rotation, production migration or grants.
```mermaid
flowchart TD
 P[Closed predecessor] --> Q[Committed successor quotation]
 Q --> R[Separate immutable reservation]
 R --> X[Exact scope and existing invoice engine]
 X --> I[Nonpayable draft]
 I --> H[Read-only recovery]
 P --> K[Unchanged history]
```
## Specific implementation and acceptance
1. Append pinned 94th scratch-only fixture (86a4b07397abe8603935e50e05c09ecde20daf4b); existing guarded bootstrap, RLS, immutable triggers, no direct grants, exact owner-internal parent helper and three narrow wrappers. Acquire revision lock before parent read, increment only for new reservation, reject prior requests and stale quote/scope. Existing exact invoice engine rechecks current authorization and eligibility.
2. Disposable adapter validates exact parameterized calls and verifies parent and invoice projection within one serializable transaction. It does not retry conflicting or unknown outcomes. Frontend uses the existing contract-bound journal and predecessor validator; no change to UI or manual.
3. New separate --successor-invoice mode preserves 93 prior pins and runs after independently completed successor quotation mode. Driver covers pre-reservation denial, predecessor/request collisions, concurrent differing reservations and exact execution, rollback on cancellation, current staff eligibility, lost acknowledgment, replay, immutable separate history, and deleted-session denial. Two Python pin/budget regressions and three Node tests added. Expected 525 Node tests/runtime, 108 Python tests, 94 native sources; require actual CI evidence before accepting.
4. No application routes, persistent production storage, capability activation, payment, capacity updates, provider or live database changes. Remaining: native evidence, successor closure/history and broader D3 operational/integration acceptance.
