# Distributed storage admission design — review only

Status: ISOLATED STATE MACHINE CANDIDATE / NOT ACCEPTED. No production binding, configuration or deployment change.

Goal: preserve the existing application and UI, exact two-heavy-operation and one-per-actor local checks, and canonical durable reservation/commit/cleanup rules. Add a deployment-wide admission layer only after agreeing on measured resource and hosted Auth budgets. Do not use a distributed lease as authorization or as proof that an uncertain provider operation did not happen.

Before: isolate-local counters, edge IP rate limiter and SQL single-use claim. After candidate: local guard remains; a server-owned admission authority grants bounded capacity for each verified actor and operation class before buffering or machine issuance. Independent cleanup uses separately reviewed capacity and credentials.

```mermaid
flowchart TD
 A[Reviewed edge and verified actor] --> B[Local admission]
 B --> C[Distributed authority: atomic lease grant]
 C --> D[Bounded request and actor-pinned app]
 D --> E[Canonical intent and private provider]
 E --> F[Record known evidence and verify]
 F --> G[Return or reconcile uncertain outcome]
 G --> H[Release only after settlement]
 I[Independent cleanup budget] --> E
```

Decisions proposed, not approved: use a single logical strongly consistent admission authority for the initial small deployment, rather than per-location rate limits as a global concurrency guarantee. Choose an implementation only after current platform limits and existing architecture are reviewed. Scope leases to server-generated opaque identifiers, verified principal, operation class and bounded lifetime. Never accept a client lease, provider identifier or arbitrary routing target. Atomic acquisition checks global count and per-principal count; idempotent release removes only the matching lease. No automatic transfer retry on lease loss. A lease timeout alone cannot prove provider settlement: expired uncertain leases must remain quarantined or require canonical reconciliation; do not automatically reassign capacity while a provider mutation may still execute. Admission unavailability fails closed before provider work. Separate bounded cleanup capacity avoids starvation by transfer traffic.

Implementation sequence: (1) verify concurrent CI and measure process/isolated runtime headroom; (2) establish maximum operation lifetime including all RPC/provider steps and cancellation; (3) choose authority, capacity, lease expiry/renewal and reconciliation protocol after platform documentation and operator review; (4) implement pure admission state machine with deterministic clock, atomic tests, no credentials in lease storage; (5) add isolated multi-runtime contention, disconnect, lost acquire/release, authority failure/restart, stale lease and uncertain mutation tests; (6) add deployment binding only after explicit review and hosted acceptance. Record rollback: disable new intake before disabling admission, preserve evidence and separately authorized cleanup, never bypass admission on failure.

Remaining design issue: response delivery lifetime and actual memory headroom need verified bounds before selecting capacity; current two-heavy-operation local ceiling is not a production recommendation. No new user-facing workflow or manual change.

### 13D4E — isolated admission state machine — 2026-12-08
Corrected f2c3af2 passed Backend CI 48072479790, Workers 48072479789 and SQL 48072479705. Workerd verified two concurrent 10 MiB uploads, duplicate/third denial and third commit after reuse (626 ms synthetic), concurrent downloads (279 ms), eight JSON admitted and ninth denied. Linux descendant workerd process: 31 samples at 20 ms, one process, baseline RSS 73,416 KiB, sampled peak 268,580 KiB, CPU tick delta 54. Not isolate heap or hosted measurement. Added unregistered pure reducer for bounded explicit policy, shared storage and separate cleanup lanes, per-principal admission, monotonic clock/fence, reserve/begin/renew, quarantine on expiry/uncertainty, exact scope and fence, unused release and trusted settled/reconciled release. Immutable validated snapshots and fail-closed malformed state; six deterministic regression tests. No durable authority or provider proof adapter yet. Future adapter must atomically persist before acknowledgment, generate unique lease IDs, authenticate all commands, verify actual settlement independently and never reset a missing/corrupt persisted state. Lost grant/begin must not retry a provider mutation; expiration retains capacity. Tests use synthetic limits 2/1 and 1 second, not production recommendations. Snapshot restoration does not prove durability or prevent storage rollback. No production binding, memory reduction, timeout compatibility resolution, UI/manual or deployment changes. CI pending. Next persistent transaction adapter, failure injection and ownership-safe memory review; hosted acceptance remains blocked.
