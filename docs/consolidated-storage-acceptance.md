# Consolidated Worker storage acceptance — candidate only

Status: **NOT ACCEPTED / production activation prohibited.** Existing production entrypoint stays API-only. The integrated candidate is CI-only.

## Decisions and architecture

Use the existing frontend UI and exact paginated contracts, no new environment or filename display. Compose an authenticated storage-free base application and independently admitted storage application. The same review and runtime predicates drive storage routing and capability discovery. Never fall back to a legacy route if a storage gate is closed. Retain the existing restricted TLS path until hosted acceptance is documented.

```mermaid
flowchart TD
 A[Frontend] --> B[Exact candidate route selector]
 B --> C[Existing direct API policy]
 B --> D[Storage edge policy]
 C --> E[Storage-free base app]
 E --> F[Authenticated capability projection]
 D --> G[Pinned actor bridge and HTTP storage app]
 G --> H[Restricted HTTP RPC and private B2]
 F --> I[Shared runtime and review predicates]
 D --> I
 J[Independent cleanup runtime] --> H
```

Before: isolated storage harness did not serve authenticated capability discovery. After: CI-only consolidated route selector delegates nonstorage operations to existing direct policy, derives discovery from base contract plus shared storage gates, preserves false legacy list/management flags and suppresses storage capability when limiter binding is missing. No claim of hosted readiness.

## Resource accounting and remaining blockers

| Bound | Candidate evidence | Acceptance gap |
| --- | --- | --- |
| 10 MiB object/part maximum | Actual workerd single and multipart boundary tests | Heap/native memory and runtime copies not measured |
| 2 heavy operations / 1 per actor, 8 total per isolate | Local guard | No cross-isolate or deployment-wide lease |
| 16 KiB request JSON, 64 KiB machine RPC response (128 KiB released page only), 256 KiB edge JSON | Explicit body collectors | Legacy status and lifecycle responses need maximum-shape proof, including UTF-8 and escaping |
| 100 rows per page, 5 slots | Strict parsers | Maximum-shape synthetic regression added; legacy status and lifecycle shapes still open; no silent truncation |
| 45 s request collection, 30 s response collection | Bounded readers | End-to-end deadlines, slow client and cancellation effects not fully measured |
| Machine issuance per request | Synthetic provider tests | Hosted session accumulation, issuance rate and signing profile not accepted |

Source-level accounting is not an upper bound: a 10 MiB single transfer allocates edge input, application input, transfer copy and provider adapter copy (up to 40 MiB explicit full-size allocations across the path, before framework/transport copies or garbage collection). Multipart similarly allocates edge, handler, orchestrator and provider part copies. Download allocates verified application buffer and edge response buffer (20 MiB explicit allocations). Two simultaneous heavy operations can multiply these allocations; cannot infer actual peak isolate memory, CPU or safe traffic capacity from test fixture success. Edge holds admission through internal response collection, not through delivery to a slow external client. Do not enable public storage until measured resource headroom, cancellation behavior and deployment-wide admission are demonstrated. No speculative retries on unknown provider/SQL outcomes.

## Acceptance sequence

1. CI verify consolidated route selection, capability parity, disabled features, actor and response bounds. Review frontend branch and maximum DTO shapes, including legacy status callers.
2. Measure actual isolated runtime memory/CPU and latency under concurrent maximum-size operations, slow requests and failures. Record environment, counts, peak and thresholds; agree concurrency budget, distributed admission and session lifecycle policy.
3. Perform read-only hosted Auth/DB and B2 inventory under separate operator approval. Review production-specific migration, exact grants, hook preservation, machine token and ordinary Auth parity as described in hosted-machine-identity-acceptance.md. Disposable fixtures are not migration scripts.
4. Establish independent transfer/cleanup credentials and verify bound private bucket and prefix with least privileges; prove deny paths and provider outcomes without real user data. Require explicit approval before any write trial.
5. Run limited hosted end-to-end trial with rollback plan, failure/recovery accounting and both managed/BYOS modes. Validate frontend capability/route parity, provider response framing, error sanitization and resource envelope.
6. Review immutable bundle, environment gates, deployment and rollback approvals; no activation until evidence recorded and reviewed. Keep prior approved configuration and rollback procedure. Disabling intake must not prevent authorized cleanup of pending evidence.

No production schema, secrets, provider data or deployment changes in this slice. No UI/user manual changes. All hosted and resource acceptance steps remain open.


## 13D4B resource fixture

Source review found parser-valid 100-row released-output pages with escaped 80-code-unit labels can exceed 64 KiB (approximately 71 KiB). Increase only released-output page RPC response envelope to 128 KiB; keep all other machine RPCs at 64 KiB and edge at 256 KiB. CI fixtures cover all four page types with 100 rows and five slots where applicable, control-character escaping (non-NUL), multibyte labels, exact response length and over-limit denial. These are parser-valid synthetic maximum-shape samples, not proof of actual hosted SQL label acceptance. Integrated 10 MiB staff transfer and simultaneous 10 MiB released downloads exercise local two-heavy-operation guard, duplicate actor and third actor denial before provider I/O and slot reuse. CI logs report actual wire response bytes and local elapsed time only. Peak isolate memory, CPU, slow external clients, eight-request total ceiling under workerd, concurrent maximum uploads, distributed admission, legacy unbounded status/lifecycle and hosted acceptance remain open. No production changes or capacity increase.

13d4b correction: Workers 48046842423 failed at integrated-output.mjs:170 after the complete 100-row staff JSON payload matched the expected projection (28,356 decoded bytes); transport omitted Content-Length. Backend 48046842283 and SQL 48046842267 passed. Frontend onlineClient request<T> consumes JSON via response.json(), while binary reader explicitly requires Content-Length. Correct the test to validate decoded payload and length only if present and unencoded for JSON, keep mandatory exact binary length and hash. Avoid cloning successful 10 MiB download bodies for assertion diagnostics. Add actual workerd eight-total-request admission/slot reuse with held caller RPC and Node verification-phase ceiling test. Corrected CI pending; no production changes. Concurrent maximum upload and isolate memory measurement remain open.

## 13D4C checkpoint
### Integration slice 13d4c: concurrent maximum upload acceptance and response timeout — 2026-12-08
Prior corrected 13d4b head 28160834ebbdd02187a1530f36ad4b39ce012d3a passed Backend CI 48047461298, Workers 48047461414 and SQL 48047461199. Actual Worker logs: staff 28356, released 71117, submitted 69417, draft 36601 decoded bytes; two concurrent 10 MiB downloads, duplicate and third denied, slot reused (315 ms synthetic); eight JSON admitted, ninth denied before Auth/RPC, slot reused. Added independent three-actor/three-submission concurrent 10 MiB upload fixture using actual Worker application, signed machine Auth, exact provider generations/hashes and durable claim/record/readback/commit assertions. Hold first two provider acknowledgements, deny duplicate and third before claim/provider, release and commit third on new request. Added candidate download response-finish cancellation on 30 s deadline, listener cleanup; no change to Node legacy attachment runtime. Deliberately retain defensive snapshots across mutable input and async repository/provider boundaries; no measured memory improvement claimed. CI pending; peak isolate memory/CPU, external slow-client delivery, distributed leases, legacy status/lifecycle max shapes and hosted acceptance open. Next measure and choose an ownership-safe allocation strategy before activation. No production config, schema, UI/manual or deployment changes.

13d4c correction: d5e1700e19cd9f7cc661bc5e2a6acdac6c4ab3cc passed Backend CI 48067159087 and SQL 48067159119; Workers 48067159088 failed the previously successful 41-byte download at compatibility.mjs:648 with 503 after approximately 30 seconds. Failure introduced by response-finish timeout/listener changes; exact bridge event incompatibility not established. Restore only the previously CI-verified candidate HTTP adapter from 28160834ebbdd02187a1530f36ad4b39ce012d3a; edge response collector deadline and existing upstream download deadline remain. Keep concurrent maximum upload fixture unchanged in functional assertions. Add Linux CI-only 20 ms descendant workerd process RSS/CPU tick sampling around upload concurrency and reuse, separate from Node fixture memory; report unavailable if process discovery fails or process set changes. This is process-level sampled RSS, not isolate peak/CPU billing, not hosted evidence or a safe concurrency proof. No defensive copy removal. Corrected CI pending. Isolate timeout regression in dedicated bridge tests before reintroducing cancellation changes. No production changes.

### 13D4E — isolated admission state machine — 2026-12-08
Corrected f2c3af2 passed Backend CI 48072479790, Workers 48072479789 and SQL 48072479705. Workerd verified two concurrent 10 MiB uploads, duplicate/third denial and third commit after reuse (626 ms synthetic), concurrent downloads (279 ms), eight JSON admitted and ninth denied. Linux descendant workerd process: 31 samples at 20 ms, one process, baseline RSS 73,416 KiB, sampled peak 268,580 KiB, CPU tick delta 54. Not isolate heap or hosted measurement. Added unregistered pure reducer for bounded explicit policy, shared storage and separate cleanup lanes, per-principal admission, monotonic clock/fence, reserve/begin/renew, quarantine on expiry/uncertainty, exact scope and fence, unused release and trusted settled/reconciled release. Immutable validated snapshots and fail-closed malformed state; six deterministic regression tests. No durable authority or provider proof adapter yet. Future adapter must atomically persist before acknowledgment, generate unique lease IDs, authenticate all commands, verify actual settlement independently and never reset a missing/corrupt persisted state. Lost grant/begin must not retry a provider mutation; expiration retains capacity. Tests use synthetic limits 2/1 and 1 second, not production recommendations. Snapshot restoration does not prove durability or prevent storage rollback. No production binding, memory reduction, timeout compatibility resolution, UI/manual or deployment changes. CI pending. Next persistent transaction adapter, failure injection and ownership-safe memory review; hosted acceptance remains blocked.

### 13D4F — transaction authority candidate — 2026-12-08
13d4e 778eb42f8c396670c2661158fd34e62e2f5bec57 passed Backend CI 48074643711, Workers 48074643646, SQL 48074643594. Added storage-neutral internal authority port: exact authority/policy/version and bounded serialized snapshot, revision counter, explicit offline bootstrap only, reducer transition inside one transaction, no grant until commit acknowledgment, no auto retry, generic errors, separate trusted settlement verifier, internal counts-only inspection. Actual SQLite temporary-file tests use WAL/FULL and independent connections, simulate rollback and lost post-commit ack, close/reopen connections, stale scope/fence, expired quarantine, missing/corrupt/wrong namespace/policy, and defective transaction port. Test fixture is not production storage, no true cross-process contention or rollback protection proof; actual deployment requires durable atomic port, independent authentication/settlement evidence, unique lease generation, trusted clock, protection against namespace reset/rollback and correct provider execution termination. No production configuration, UI/manual or provider changes; CI pending. Existing download bridge timeout issue, memory optimization, concrete platform selection and hosted acceptance remain open.

### 13D4G — multi-process contention and settlement evidence binding — 2026-12-08
13d4f af7a1a7e75b3601430e4cbfa1b12274ff09b3216 passed Backend CI 48078132747, Workers 48078132665 and SQL 48078132688. Added six independent Node processes synchronized at a barrier, sharing a temporary WAL SQLite database; assert exactly two storage grants, one cleanup grant, three denials and monotonic persisted fencing after reopen. Tighten settlement: validate phase/scope against persisted snapshot, pass immutable exact lease to independent verifier outside transaction, then compare entire lease atomically before release; concurrent renewal/quarantine denies stale proof. No production proof verifier implemented; verifier must prove canonical outcome AND cessation of execution, not just receipt or time. Existing lost release acknowledgment fixture now injects after actual release transaction, not preflight inspection. CI pending.

See distributed-storage-admission-design.md for the platform assessment. Production unchanged; actual distributed binding, rollback protection, provider settlement proof and memory/cancellation acceptance remain open.
