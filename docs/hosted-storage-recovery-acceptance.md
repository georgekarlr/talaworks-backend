# Hosted storage recovery barrier and acceptance — 13D6L

Status: **DESIGN ONLY / NOT ACCEPTED / NO ACTIVATION.** 2026-12-09. This record is a proposed engineering gate, not a runbook authorizing production operations. The current production entrypoint remains unchanged.

## Verified baseline

13D6K1 bae5a8154ce54ef322dcb636baf5e875b75960be: Backend CI 48152488401, Workers 48152488314, SQL boundary 48152488336 all succeeded. In the Workers log, unrecorded provider finish remained quarantined; committed receipt recovery, lost recovery acknowledgment, restart and read-only replay passed; standalone prepared storage reconciliation also passed. Provider/RPC execution and recovery markers in the HTTP bridge tests are synthetic and retained in the host process. The standalone execution ledger is SQLite-backed locally. Neither proves hosted durability or remote termination.

Latest sampled descendant workerd process RSS (20 ms intervals): single transfer workload baseline 74,072 KiB, peak 218,128 KiB (46 samples); multipart baseline 76,024 KiB, peak 191,684 KiB (34 samples). These are process measurements, not isolate memory, nor upper bounds. Local two-download elapsed 424 ms is not hosted latency. Earlier actual loopback cancellation showed normalized signal did not abort while mock provider work completed. No resource budget or remote cessation accepted.

## Goals and decisions

Keep existing Pages frontend, canonical API, Supabase Auth and restricted HTTP RPC, private B2, separate cleanup identity and current UI. Do not add public recovery routes, expose filenames/physical identifiers, migrate providers, broaden roles, create a new paid service, or enable any gate. Use the existing prepared admission reducer, persistence and independent journal as candidate interfaces, not as a deployed authority. Keep storage disabled while proof is unavailable. No automatic retries of unknown remote mutations or recovery releases.

Before: local independent proof fixtures and exact prepared successor, but no enforceable hosted execution barrier, production operator authentication or independently administered rollback witness. After this design: explicit recovery protocol, evidence schema requirements, negative tests and acceptance ledger; no executable change.

## Proposed trust architecture

```mermaid
flowchart TD
 P[Existing Pages UI] --> W[Canonical API Worker]
 W --> A[Private SQLite admission authority]
 A <--> J[Independent prepared journal and epoch witness]
 W --> E[Private execution broker candidate]
 E --> X[Bound Supabase RPC and B2 operations]
 E --> L[Durable operation evidence]
 O[Authorized recovery operator] --> R[Private recovery coordinator]
 R --> E
 R --> L
 R --> J
 R --> A
 C[Independent cleanup identity] --> X
```

The broker/coordinator and witness are proposed, unimplemented components. All storage and cleanup execution paths that can affect the scope must participate in the barrier (including older deployed versions and legacy paths). A service binding authenticates the configured service boundary, not an arbitrary actor/lease supplied by a caller; enforce pinned actor, route, epoch and fence inside the trusted boundary. Keep provider credentials only in reviewed execution components; no direct alternate path around the barrier.

### Persistence options — decision pending

* SQLite Durable Object: appropriate candidate for serialized authority and local durable evidence. Cloudflare offers object point-in-time restoration, so two objects in one administrative/restore domain are not sufficient proof against joint rollback.
* Existing Supabase PostgreSQL: evaluate narrowly granted transactional journal/epoch witness RPC with exact compare-and-set and durable receipts. Existing project may be restored along with canonical data; this alone is not proof against joint rollback. No new role/table or connection implementation approved. Do not expose private schema, reuse a privileged secret key, or make an extra driver mandatory.
* Independently administered durable witness: required to detect common restore, stale epoch and replay across both stores; evaluate isolation of backup/restore controls, monotonically anchored epochs, consistency, authentication, availability, cost and audited recovery. Do not assume eventually consistent cache, object listing or ordinary logs suffice. No vendor/account/project selected. If the independence requirement cannot be met, keep deployment blocked; never auto-initialize missing witness.

Separate code version rollback from data restoration. On any suspected rollback of authority, journal, evidence or canonical database, freeze admission and cleanup mutation scope; establish independent current epoch, inventory all outstanding work and restore only under approved recovery. A new epoch is not a substitute for resolving old in-flight mutations.

## General and specific logic

1. Register operation before remote work. Persist an immutable intent bound to authority ID/epoch, lease ID/fence, actor/session, operation kind, exact registered method/path and domain, destination manifest fingerprint, canonical reservation/session/object generation (when known), revision and attempt IDs. For downloads include exact authorized read target. Never include raw token, original filename, payload or provider secret. Store private identifiers only in restricted evidence; redact logs.
2. Before each remote call, broker atomically verifies current epoch, lease phase and scope, and registers a unique per-call intent with immutable parameters digest and state outstanding. Persist before dispatch; no repeated dispatch after missing acknowledgment. Call acceptance must be serialized against the barrier. A crash before or after sending an intent leaves it unknown until independently resolved. Reject delayed callers, old builds and fences; track cleanup/read/write paths, including service-side work after browser disconnect.
3. On unknown outcome, quarantine lease and close affected scope. Do not discard pending prepared ticket. Operator initiates private, authenticated recovery with reason, exact historical scope, current epoch and separate audited approval; the verifier derives lease and canonical reference from trusted records. Reject missing/unreviewed approval, stale/duplicate operation references and privilege drift. Operator cannot supply a boolean "completed" proof or a replacement digest.
4. Acquire durable recovery barrier: atomically prohibit new starts for the scope (and relevant lane or whole authority if overlap cannot be bounded) and persist barrier identity/epoch. Capture every admitted/in-flight call, including pending dispatch intents. Establish actual end of all relevant execution through independently trusted evidence. Worker timeout, abort signal, request return, HTTP status, credential revocation alone, or provider list absence do not demonstrate that an already accepted remote request cannot complete later. Where provider cannot enforce fencing or provide reliable terminal evidence, remain quarantined; do not bypass with elapsed time or retries. No automatic barrier expiry.
5. Observe exact canonical record and physical generation/bytes/hash, and prove outcome with operation-specific read-only probes. Capture exact immutable observation plus barrier identity and authoritative checkpoint head. For unknown journal commit use existing old/prepared successor protocol only; never adopt arbitrary state. For missing/contradictory state remain blocked. No mutation as part of a read-only proof; separate authorized cleanup/recovery transaction if ever reviewed.
6. Reverify operator authority, barrier, epoch, scope, canonical outcome and exact lease in the final prepared release transition; the barrier must remain effective through durable release and acknowledgment. The existing authority's proof outside transaction and lease compare alone do not ensure this cross-service invariant; future composition must enforce it. Concurrent recovery attempts fail closed or return already-verified absent state, never release another lease. If acknowledgment lost, inspect independent head and persisted result, do not repeat mutation. Do not reopen scope if checkpoint/witness unavailable. Reopen only after independent proof of committed release and new fenced admission; stale execution remains permanently denied.
7. Record redacted audit result and release only that lease. Receipt replay is an explicitly authorized new request, not automatic retry. Keep normal reads/cleanup disabled wherever their operation could invalidate proof; unrelated operations only when isolation is established. A quarantine may be indefinite; escalate operationally, never loosen evidence to improve availability.

### Operation outcome matrix

| Operation | Candidate terminal evidence | Refuse release |
| --- | --- | --- |
| Single transfer committed | Exact claim, provider generation, recorded stored fact, verified hash/length and canonical receipt plus terminal execution | Unconfirmed claim/put/commit or ambiguous generation |
| Definitive rejection | Exact canonical rejection without effect, no dispatch/outstanding work, terminal barrier | HTTP 4xx alone |
| Download | Authorized exact generation, complete verified read or definitive no-effect rejection, terminal execution | Aborted client or incomplete remote read alone |
| Multipart part | Exact part attempt, geometry, provider digest and canonical confirmation, terminal execution | Pending/unrecorded part or mismatched digest |
| Multipart finish | Exact finished generation and canonical finish marker plus terminal execution | Provider finalized but marker missing; do not auto-repair |
| Multipart commit | Exact authorized canonical receipt with complete verified readback and terminal execution | No receipt, contradictory state, unknown commit |
| Cleanup | Exact cleanup target/fence and terminal provider/canonical cleanup evidence | Unknown delete/cancel, possible late write |
| Prepared journal | Exact old or pre-recorded successor and independently established writer quiescence | Missing witness, unknown successor, simultaneous restore |

These are evidence requirements, not claims that B2 or hosted Auth provide the requisite terminal/fencing primitive. B2 finish/list/cancel API results establish particular object facts, not universal cessation of in-flight calls.

## Hosted acceptance gates (all OPEN unless marked)

| Gate | Required artifact / pass condition | State |
| --- | --- | --- |
| L0 local CI | All three workflows; exact synthetic regressions and commit links | PASS local only |
| H1 inventory | Read-only verified deployment, compatibility date, existing gates, Auth signing/claims/rate limits, bucket permissions, recovery point and operator roles; no secrets in logs | OPEN |
| H2 trust/rollback | Independent witness selection and explicit failure-domain/restore review; deny joint rollback and missing or stale witness; approved backup/restore drill | OPEN |
| H3 broker and recovery | No bypass across versions and cleanup; durable per-call intent, nonexpiring barrier, independent terminal evidence; deny delayed dispatch, active remote work, marker drift, concurrent recovery, unknown ack, stale epoch | OPEN |
| H4 resource | Hosted isolated synthetic max object, max part, downloads, page/status/lifecycle shapes, bounded slow client/disconnect and failure workload; measured per-isolate memory (heap plus native/transport), CPU, wall time, subrequests, DO contention, error rates, machine issuance and session counts | OPEN |
| H5 credentials and canonical parity | Separate approved transfer/cleanup credentials, real role and deny tests, ordinary Auth parity, exact physical generation and integrity, managed/BYOS scope, no unauthorized access, no real user data | OPEN |
| H6 limited hosted trial | Explicit separate approval and isolated synthetic scope, reviewed immutable bundle, no automatic public activation; successful recovery and rollback drill with evidence preserved | OPEN |
| H7 release review | Reviewer-approved immutable evidence, frontend lockfile and route/capability parity, production budget and rollback procedure; default-deny configuration until approval | OPEN |

Resource acceptance proposal (not a selected production budget): start trial with one storage operation globally and separately bounded cleanup, no more than one per actor; use existing local ceilings as upper limits, never raise them to pass. Cloudflare documents 128 MB isolate memory limit; proposed headroom gate <=75% of documented applicable limit under full observed workload, including concurrent JSON and any cleanup overlap; if per-isolate measurement unavailable or incomplete, H4 stays open. CPU <=75% of configured applicable limit for tested worst cases; no platform limit errors, unexpected 5xx, dropped bodies, incorrect receipts, unaccounted leases, or privilege drift; intentional fail-closed responses must exactly match expected result and remain accounted. Document workload mix, sample counts, configuration and measured maxima/p95/p99; latency SLO, test duration, traffic model, auth issuance budget and costs need explicit reviewer agreement before trial. Test 10 MiB object/part bound and 100-row/five-slot/escaping projections; legacy status and lifecycle maximum shape still require evidence. No process RSS conversion to isolate budget. Cloudflare waitUntil extension after disconnect does not prove external cancellation.

## Implementation sequence (future, separate checkpoints)

1. Review this design and choose verified trust/failure domains, operator roles and immutable evidence schema. No hosted mutations in this step.
2. Implement unregistered composable operation ledger and recovery barrier ports, with fail-closed exact validation and deterministic state reducer. Unit test races, stale/unknown refs and lost acknowledgments, including proof invalidation while release waits.
3. Exercise private local broker with real Worker/SQLite fixtures and synthetic delayed work, fault injection, restart and restore; demonstrate all dispatches participate. Preserve original integration tests and fail-closed behavior.
4. Evaluate actual hosted provider cessation and witness guarantees via documentation and approved isolated read-only inventory; if no enforceable proof, stop. Produce resource measurement plan with agreed thresholds and no live credentials in CI.
5. Review production-specific schema/configuration and rollback plan, then obtain explicit authorization for isolated synthetic hosted tests. Do not apply disposable SQL fixtures to production.
6. Only after all gates have evidence and independent reviewer approval, consider production wiring and separately approved activation. Rollback closes intake, preserves authority/journal/cleanup evidence, revokes appropriate dedicated credentials only under operator plan, and never clears quarantines or pending tickets by reset.

## UI and documentation

Adapt existing UI, no new screens or user-visible recovery controls; retain existing errors and capabilities. Production disabled means no user manual change. Operator documentation is technical and internal; no secrets or identifiers from live resources in public repository.

## Public references reviewed 2026-12-09

- Cloudflare Workers limits: https://developers.cloudflare.com/workers/platform/limits/
- Cloudflare SQLite DO storage and PITR: https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/
- Supabase database backups: https://supabase.com/docs/guides/platform/backups
- B2 exact operation semantics: https://www.backblaze.com/apidocs/b2-finish-large-file ; https://www.backblaze.com/apidocs/b2-list-parts ; https://www.backblaze.com/apidocs/b2-cancel-large-file
- Existing repository: hosted-machine-identity-acceptance.md, distributed-storage-admission-design.md, consolidated-storage-acceptance.md.

Public documentation is not proof of account entitlements, live configuration, independent hosted guarantees or operator authorization. No live account inventory or mutation performed.

### 13D6M — unregistered execution ledger and durable freeze candidate — 2026-12-09
13D6L 6a371e2feeaf09bbc1f2fc54297c2a2b2713e55b passed Backend CI 48219434897, Workers 48219434803 and SQL 48219434926. Add a bounded canonical serialized execution ledger, dedicated transaction port, immutable authority/epoch/lease/fence/actor/session/route/manifest/intent digest reference, exact sequential call intents and observations, no duplicate dispatch authorization, nonexpiring global freeze, and separately injected recovery verifier with compare of exact snapshot digest before staging proof. Late observations invalidate proof; stale/concurrent verification and uncertain acknowledgment fail closed. Deliberately one operation slot, 64 call ceiling, no recycle, unfreeze, release, dispatch or epoch migration: this is a conservative prototype, not production throughput or actual durable execution integration. Existing trusted caller must separately verify active admission lease and current independent witness epoch; no external cessation verifier, authorization, actual broker wiring or rollback witness supplied. Tests use in-memory transactional fixture with before/after commit failures and reopen, not actual SQLite or hosted storage. No production route/config/migration/provider/credentials/UI/filename/manual changes. CI pending. Next actual local SQLite execution ledger fixture, then review barrier composition and proof lifetime through prepared release; all hosted gates remain open.

### 13D6N — local SQLite execution ledger and recovery freeze — 2026-12-09
13D6M 7ac2e928c95f11e9997970c60f6659e74d00f1dc passed Backend CI 48219981369, Workers 48219981364 and SQL 48219981366. Add CI-only dedicated SQLite Durable Object per test case using existing synchronous transactional persistence/sync port, explicit offline seed, fixed synthetic scope and private verifier service binding. Actual workerd fixture tests duplicate intent contention, exact scope rejection, rollback and lost start/freeze/certification acknowledgments at the correct transaction, noncanonical record rejection, unknown-outcome denial, restart preservation, delayed observation while verification is held and concurrent proof comparison. Verified proof remains frozen; no release, dispatch, recycle or epoch migration introduced. Verifier is a host-process mock, not a real remote cessation oracle or independent hosted witness; ledger still not bound to actual admission lease or provider dispatch. Local persistence is not rollback protection. No production source/configuration, schema, provider, credentials, UI/filename/manual or deployment changes; CI pending. Next compose private execution authorization with active admission lease and trusted epoch, then verify barrier lifetime through prepared release without bypass. All hosted gates remain open.

### 13D6O — prepared authority observation and guarded ledger intent — 2026-12-09
13D6N 336d4a1a0dd61585da412e252dcdddd95bcbd1fb passed Backend CI 48220700457, Workers 48220700422 and SQL 48220700301. Add internal exact active lease observation via existing prepared transaction path (expiry, exact lease and journal checks), plus unregistered composable intent-registration adapter that checks trusted epoch and exact lease before/after persisted register/start, then checks unchanged ledger snapshot and closed barrier absence. Result is explicitly recorded-not-dispatchable, no reusable permit, provider callback, settlement or release. Failed postcheck or lost acknowledgment retains outstanding intent, never retries or rolls back. Six local transactional tests cover reserved/active, drift, quarantine, expiry, renew, pending journal, lost ack, barrier races, duplicate intents. Double observation cannot establish atomic cross-store execution authorization: authority/witness can change after last check, a delayed dispatch can race freeze. No claim of real fence enforcement, active hosted witness or barrier through admission release. Next design atomic broker-owned dispatch/close boundary and release protocol (no bypass and no assumed remote cessation); do not connect these results to provider I/O. No production entrypoint, configuration, migration, credentials, UI/filename/manual or deployment change. CI pending; all hosted acceptance gates remain open.

### 13D6P — single-owner synthetic initiation and freeze boundary — 2026-12-09
13D6O a92950d09119aad143624f8047a3c19787fd6cfe passed Backend CI 48221115735, Workers 48221115654 and SQL 48221115658. Add unregistered synthetic-only broker candidate, one fresh registered owner, one in-flight effect, synchronous local close latch before awaiting freeze, acknowledged guarded intent before synthetic initiation, no await between final local close check and callback invocation. Freeze waits only for entry (not effect completion), retains outstanding intent and permits late observation while closed; certification denied while local effect outstanding and still requires injected independent verifier. Unknown outcome or lost intent/observation/freeze ack permanently closes owner; no retry, re-register, unfreeze, release or reusable grant. Six additional regression cases exercise exact sequential intent, duplicate contention, freeze while intent acknowledgment held, freeze during held effect, late observation, missing proof, lost acknowledgments, quarantine, expiry and epoch drift. Uses actual candidate prepared authority and ledger with in-memory transactional ports; no external I/O. **This is not atomic distributed authorization:** only a single trusted owner with all initiation/freeze through it is covered; independent authority/witness changes after last observation, durable owner exclusivity, provider dispatch/cessation, delayed remote work, and proof lifetime through prepared release remain unsolved. No use of recorded-not-dispatchable result as a real provider grant. Next exercise the prototype in a private local SQLite/DO composition, then review independent durable owner fencing and release protocol before real provider dispatch. No production entrypoint, config, migration, credentials, UI/filename/manual or deployment change. CI pending; hosted gates remain open.

### 13D6Q — private local composed synthetic broker runtime — 2026-12-09
13D6P 47db3e7e4e7190572539951a36a73053356ac55f passed Backend CI 48221549096, Workers 48221549199 and SQL 48221549086. Add CI-only local SQLite broker, admission and prepared journal objects, fixed synthetic active lease and exact scope, private mock effect/proof service. Exercise actual prepared observations and ledger persistence, sequential synthetic operations, duplicate owner registration, delayed intent acknowledgment freeze, active effect freeze, denial of certification while outstanding, late observation, lost synthetic start/freeze acknowledgments, unknown effect, quarantine and restart. Existing scope cannot be registered by a restarted owner; all capacity remains charged, no release or settlement. Test-only epoch witness is constant; mock effect/proof ledger in host memory, no independent hosted evidence. Broker uses one live object owner and the same local close latch; callback invokes private synthetic service after ledger inspection and does not establish atomic remote dispatch or cross-store fencing. Lost start/freeze acknowledgments injected after candidate operation returns; prior SQLite tests cover transaction-level faults. No actual provider, remote cessation, durable owner migration, independent rollback witness, release protocol or production integration claimed. No production code/config/migration/credentials/UI/filename/manual or deployment change. CI pending; next design/verify sealed proof lifetime and exact prepared release with no new owner or bypass, under synthetic-only boundaries. Hosted gates remain open.
