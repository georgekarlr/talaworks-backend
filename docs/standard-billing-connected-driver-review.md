# Connected private billing driver review
2026-12-13 — review only; no production authorization.
## Baseline and goal
[Backend CI 49100795091](https://github.com/georgekarlr/talaworks-backend/actions/runs/49100795091) at 566eb9c3cd1a0a56f40c95d6baae5518b5623f7d passed 513 Node tests/runtime, 84 Python tests and 82 SQL sources, including restricted rollback-only boundary and actual overlapping payer revocation. [Frontend CI 49100576670](https://github.com/georgekarlr/talaworks/actions/runs/49100576670) at 86270decd0cf67e71ed6f587f0572a99e9d2c3cb passed 164 tests. Keep those exact sources and independent checkpoints.
## Before / after, cause / solution
Previously native fixture and TypeScript service/transaction adapter were verified separately. New isolated connected mode replays the 82 verified sources, then a fixed 83rd source installs the same synthetic wrapper boundary in that scratch cluster only. Unlike rollback-only boundary, its fixture role must survive across separate driver connections; destroy whole cluster on exit. It is not a production migration, bootstrap role or privilege design. No real credentials, DSN, service endpoint or user records. Connection uses already verified generated Unix socket, no TCP. Explicit test marker and role checks, exact socket permissions and owner, loopback-only, non-root, read-only checkout and no host credentials. CI installs existing lockfile dependencies before offline run, mounts pinned Node binary read-only and uses existing pg dependency without package changes.
```mermaid
flowchart TD
 A[82-source verified prefix] --> B[Fixed temporary driver wrapper setup]
 B --> C[Node pg client over private Unix socket]
 C --> D[Existing fixture transaction adapter and review service]
 D --> E[Scoped discovery and database-generated draft]
 E --> F[Actual commit or rollback]
 F --> G[Exact replay and independent row counts]
 G --> H[Destroy scratch database]
```
## General and specific implementation
1. New exact source pin, preserved 82 prefix, byte budget and two Python tests. Keep existing independent 80, 81 and 82 modes. Separate driver mode has no generic program or connection options. Python verifies PG17 socket first; runs fixed Node script with sanitized environment, bound timeout and cluster cleanup. Existing role setup remains synthetic only.
2. Actual pg Client connection for each command, always destroyed; use existing service and fixture adapter without implementing production transport. Test authorized account/contract discovery, unrelated org and mismatched session rejection, authoritative quote amounts (4500 monthly, 54000 annual), exact replay and nonpayable invoice. Independently inspect persisted draft/evidence/invoice counts.
3. Cancel after actual quote query before commit; assert rollback. Simulate loss of acknowledgment *after* actual successful COMMIT by throwing in fixture connection wrapper, not by claiming a real network fault. Assert unknown outcome, one additional committed draft and exact replay recovery. Check closure of connections. Delete synthetic session in a committed observer query, then deny fresh discovery and quote. This is not concurrent session-deletion verification. No payment, quota or workflow activation.
4. New expected CI targets: 513 Node tests/runtime unchanged, 86 Python tests, 83 SQL sources plus connected driver regression. Native verification pending. No frontend UI changes or manual edits; existing unavailable state still accurate. Production-grade role, trusted live credential binding, actual API, concurrent session/staff changes, reverse-order revocation and D3 operational verification remain outstanding. No deployment or payment.
