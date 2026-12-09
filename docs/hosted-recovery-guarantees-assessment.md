# Hosted recovery guarantees and witness assessment — 13D6T

Status: **RESEARCH COMPLETE / HOSTED GUARANTEES UNVERIFIED / NO ACTIVATION.** 2026-12-09. This is an architecture decision record, not permission to configure accounts, buy services, issue credentials, perform restores or deploy.

## Verified baseline and decision

13D6S ec80ac6086848dcc970ebac1e28b572c4896ca71: Backend CI 48224528739, Workers compatibility 48224528784, SQL boundary 48224528738 all passed. Worker log explicitly confirms sealed synthetic recovery, denied and competing release, lost journal acknowledgment, restart, new fence and old owner denial. Prior broker log confirms delayed entry freeze and late observation tests. Local synthetic execution proof and constant epoch are not hosted evidence.

Keep Pages, canonical Worker, Supabase Auth/Data API and private B2. No provider migration, new paid service, production code, schema, credentials or gates selected/changed. Keep actual remote execution recovery disabled when cessation cannot be established. Retain the local sealed recovery implementation as a candidate and regression harness. Do not replace missing proof with availability targets.

## Provider guarantees and limitations

| Surface | Documented capability | Missing guarantee for TalaWorks |
| --- | --- | --- |
| Cloudflare SQLite DO | Transactions, storage input/output gates and point-in-time recovery | Gates protect object storage operations; they do not atomically commit a remote B2 or Postgres mutation. An independently restored object can carry old state. |
| Cloudflare deployment | Versioning, gradual deployment and one assigned running version per DO | Different Workers may run different versions; old in-flight external work is not proved terminated by deployment or rollback. |
| Supabase/Postgres | Database transactions, row locking, statement timeouts, database backup/restore | Fencing a DB mutation requires all affected RPC paths to enforce the same epoch, scope and fence within the transaction. A committed response may be lost. SQL lock/timeout cannot fence B2. |
| Backblaze B2 | File IDs, multipart part facts, completion, cancel, scoped keys, exact version operations | No universal lease-fence parameter or guarantee of cessation of all accepted/in-flight requests established by the reviewed API docs. List absence, cancel success, or disabling a key alone is insufficient proof. |
| B2 Object Lock | Compliance-mode retention of a file version | Retention is not a linearizable monotonic head or proof of absence of later versions/branches. |
| Cloudflare R2 | Strong consistency and atomic conditional writes | Conditional head updates may support compare-and-set; common administration, restore/deletion, stale writers and bootstrap are not solved by consistency. |

Sources are public documentation reviewed 2026-12-09; account features, entitlements, pricing, configuration, live privileges and support commitments were not inspected. Supabase changelog markdown index could not be retrieved; current backup and timeout pages were accessible. No implementation depends on undocumented product behavior.

### Witness choices (proposal; no vendor selected)

1. Existing DO journal: use for local serialization and exact prepared successor. Not independent if authority, ledger and journal can be restored together.
2. Supabase private transactional witness: preferred candidate to evaluate for narrow compare-and-set RPC without introducing a DB driver. A private row locked/updated in one transaction can enforce sequence, expected digest, epoch and durable transition receipts. Canonical database restore can roll it back; not sufficient alone. A separate project is only independent if administration, backups, credentials, disaster recovery and evidence of latest state actually differ. Never grant broad SQL or reuse privileged application credentials.
3. R2 conditional head: evaluate as a separate transactional-head candidate; a separately administered account/failure domain would require explicit approval. Conditional writes do not prevent authorized reset/deletion or common control-plane failure. Do not infer independence from a different bucket.
4. B2 compliance-retained version archive (or equivalent independently governed immutable archive): evaluate for signed checkpoint evidence, not for a current writable head by itself. Use exact generation identities; detect competing branches, missing links, stale listings and expired retention. Do not choose newest by time or name alone. Separate keys, scope, custody and retention; no user file contents/filenames, personal data or raw credentials. Archive only minimal opaque IDs, digest, sequence and authenticated evidence. Any retention changes require separate approval and retention/privacy review. A retained version alone does not choose the unique current head.
5. Independently administered witness service: required if combinations above cannot detect coordinated restores and protect the monotonic authoritative head. No assumption of protection against compromise of every trust domain; define the threat model and residual risks with reviewers first.

Recommended evaluation order: review existing account separation and capabilities read-only (H1); evaluate transactional witness plus independent immutable checkpoint anchoring (H2); only then consider a separately authorized isolated prototype. No live account inventory or service provisioning performed.

## Specific cause and solution boundary

The 13D6R seal is structurally immutable under valid ledger transitions, and 13D6S verified local prepared release. Restoring both stores to a consistent old checkpoint can nevertheless resurrect a historically used lease, epoch and proof. A before/after witness check also leaves a gap before final prepared commit if the witness can change independently. An in-memory broker close latch prevents new local initiation, not an accepted provider request completing after restart.

Proposed contract (not yet implemented): independently protected current head includes authority namespace, epoch, monotonically increasing sequence, previous head digest, exact admission checkpoint digest, execution ledger/checkpoint digest or bounded manifest of scoped records, operation phase, and unique transition identity. State transitions require exact prior head and authenticated ownership. Persist a pending transition before mutation and only advance to the exact prepared successor after durable acknowledgement. Do not clear an unknown pending state by expiry or automatically bootstrap missing state. For restoration or witness drift, close intake and provider dispatch. Recover only with exact preserved evidence, verified exclusive owner/epoch barrier, and independent approval. Never adopt an arbitrary successor or increase the epoch just to release old work.

For DB operations, a future fence-aware RPC must validate the active epoch/fence, immutable actor/session/manifest/attempt and operation intent against the same protected transaction boundary that performs the canonical mutation. All normal, staff, cleanup and legacy mutation paths must participate. Record a durable operation receipt transactionally, reconcile only using scoped read-only evidence, and retain unknown outcomes. Do not hold a database transaction across external provider calls; it cannot create a cross-provider atomic transaction. No schema change here.

For B2, classify exactly which remote call was accepted, what effect is independently observed, and whether the provider guarantees no delayed request can still run. Request explicit documented semantics/support confirmation for delayed upload/finish/cancel/delete, token revocation, duplicate request semantics and terminal status. A canonical receipt proves a committed logical effect, not cessation of all external requests. If there is no enforceable terminal evidence, the operation remains quarantined indefinitely. Any alternative architecture that bounds the risk without proving cessation requires separate review of the safety invariant and is not accepted by this record.

## Proposed architecture (trust boundaries, not deployed)

```mermaid
flowchart TD
 UI[Existing Pages UI] --> API[Canonical Worker]
 API --> B[Private broker and admission boundary]
 B --> J[Prepared authority and ledger]
 B --> DB[Scoped fenced canonical RPC candidate]
 B --> P[Private B2 execution]
 J --> W[Independent monotonic witness candidate]
 W --> A[Independent retained checkpoint evidence candidate]
 O[Authorized recovery operator] --> R[Private recovery coordinator]
 R --> W
 R --> J
 R --> V[Independent terminal evidence verifier]
 V --> DB
 V --> P
 R -->|Only after all gates| B
```

The witness and archive may not be writable or restorable by the same ordinary execution identity. Restore permissions and signing/approval authority must be explicitly reviewed; service bindings alone do not authenticate operation identity. No public recovery UI.

## Verification matrix and sequence

| Test / artifact | Required acceptance | State |
| --- | --- | --- |
| Separate authority, journal, ledger and witness restore exercise | Old consistent snapshots and joint restore denied against independent head; missing/unavailable witness denies | OPEN |
| Exact head compare-and-set contention | Single accepted transition; lost acknowledgement retains exact pending or successor; stale branch rejected | OPEN |
| Witness change during prepared commit | No stale release or usable grant, no pending ticket reset | OPEN |
| Mixed version / alternate path inventory | Every storage/cleanup call participates in barrier; no legacy route bypass | OPEN |
| Scoped DB transaction fencing | All RPC mutations enforce current epoch/fence and reject stale actor/attempt even after delay; exact receipt | OPEN |
| Actual B2 terminal evidence | Delayed/duplicate/unknown requests classified for every supported operation; no proof by timeout/list absence | BLOCKED pending guarantee |
| Credential and operator boundaries | Dedicated scoped identities and independent approval verified without secret disclosure | OPEN |
| Hosted resource evidence | Measured applicable isolate memory, CPU, contention and request budget; agreed workload and thresholds | OPEN |
| Isolated hosted trial / release review | Explicit authorization, no user data, immutable evidence and reviewed rollback | OPEN |

Implementation order: (1) read-only inventory with scoped access and sanitized evidence; (2) specify and locally test independent head/epoch witness port and rollback fault injection without production credentials; (3) document ownership, restores and pending-transition behavior; (4) obtain provider guarantee and design complete broker/DB fencing with all paths; (5) review immutable witness choice, costs, and privacy/retention; (6) only after separate authorization run an isolated hosted synthetic test; (7) evaluate H1–H7 and leave activation disabled until accepted. A local witness prototype is useful for fault testing, not a substitute for the actual independent hosted guarantee.

## Public references

- https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/
- https://developers.cloudflare.com/durable-objects/deployments/durable-objects-code-updates/
- https://developers.cloudflare.com/workers/versions-and-deployments/gradual-deployments/
- https://developers.cloudflare.com/r2/reference/consistency/
- https://developers.cloudflare.com/r2/buckets/bucket-locks/
- https://supabase.com/docs/guides/platform/backups
- https://supabase.com/docs/guides/database/postgres/timeouts
- https://www.postgresql.org/docs/current/explicit-locking.html
- https://www.backblaze.com/apidocs/b2-cancel-large-file
- https://www.backblaze.com/apidocs/b2-finish-large-file
- https://www.backblaze.com/apidocs/b2-list-parts
- https://www.backblaze.com/apidocs/b2-delete-key
- https://www.backblaze.com/docs/cloud-storage-application-key-capabilities
- https://www.backblaze.com/docs/cloud-storage-object-lock

## UI, manuals and current disposition

Preserve existing UI design, capability predicates, errors and filename privacy. No user manual update required; no user-facing change. L0 passes locally; H1–H7 remain open. B2 terminal guarantee unresolved; do not wire real provider recovery. No account action or deployment.

### 13D6U — fixed-epoch monotonic recovery witness candidate — 2026-12-09
13D6T bd07551c1ad90b1fd521bed5bd34ddce953bb140 passed Backend CI 48227406607, Workers 48227406754 and SQL 48227406741. Add unregistered dedicated transactional witness port, bounded canonical records, exact admission/journal/execution byte-digest vector, authority and fixed epoch, monotonic sequence, predecessor digest and transition identity. Compare denies pending/mismatched heads or observed bytes; prepare persists one exact successor; advance accepts only the exact pending ticket and observed successor. Results explicitly not dispatchable; no cancel, reset, bootstrap, epoch migration, grant or release. Six tests exercise independent local SQLite files, coordinated restore of all three observed domains while witness stays current, same-sequence branch, contention, lost prepare/advance acknowledgments, missing/corrupt/foreign state and malformed vectors. Snapshot bytes are synthetic, hashing is not semantic validation; trusted reader and actual exclusive barrier must separately establish observed state. A witness restored along with all other stores cannot detect that restore by itself. No actual hosted independent domain, external approval or provider cessation proved; no integration with production authority. CI pending. Next compose candidate with actual local prepared authority/ledger records and independently anchored restore fault scenarios, without enabling hosted operations. No production config/schema/credentials/UI/filename/manual/deployment changes.

### 13D6V — semantic checkpoint planning and actual reducer restore regression — 2026-12-09
13D6U 6ece3d03eb19cf45f721389b7a6c8fa0f9d7ec18 passed Backend CI 48228282762, Workers 48228282708 and SQL 48228282709. Add read-only execution snapshot decoder and unregistered synthetic offline checkpoint planner. Strict subset: exactly one matching storage lease and execution scope, valid admission state, clean prepared journal matching exact admission bytes, fixed epoch, active/unfrozen or quarantined/frozen state. Derive deterministic quarantine+freeze successor using actual prepared authority and ledger in private scratch cells, preserve outstanding calls, no certification/release. Tests create actual candidate records in separate local SQLite files, witness prepares exact derived vector before fixture writes, reject mixed state and stale coherent joint restore, verify lost prepare/advance acknowledgments and pending state across witness reopen. Explicit negative limitation test demonstrates restoring witness too defeats local comparison. Fixture writes are manually controlled fault injection, not a production cross-store commit coordinator; planner never writes live stores or provides a grant. Semantic validation is deliberately limited to these two shapes, not a general proof of history, external cessation or all RPC paths. No automatic recovery, retry, new service, production config/schema/credentials/UI/filename/manual/deployment change. CI pending. Next review independent witness anchoring and guarded local checkpoint application protocol; all hosted gates remain open.

### 13D6W — guarded synthetic checkpoint application — 2026-12-09
13D6V b9af2d757ab337ddc058bb5341d7a547d3d988d5 passed Backend CI 48229577283, Workers 48229577158 and SQL 48229577061. Add unregistered synthetic-only coordinator that derives the exact quarantine/freeze successor from existing reducers, prepares the independent witness before any changed operational bytes, checks exact expected prefix and pending ticket before each transactional per-store compare-and-write (execution freeze first, then admission and journal), validates complete successor, advances witness and compares final observed vector. The local busy/failed latch and witness pending ticket block competing cooperating applications; partial commits and lost acknowledgments retain pending or committed successor without automated retry, reset, resume or release. Six additional local SQLite tests exercise exact ordering, contention, lost prepare/per-store/advance acknowledgment, changed bytes and stale restoration. This coordinator requires externally enforced exclusive access to ALL participating stores, including normal authority observation, ledger operations, restoration and recovery. It is not an atomic cross-store transaction, a durable multi-owner lock, or authority for real provider calls; prefix checks cannot prevent arbitrary nonparticipating writers. It writes a derived synthetic successor directly under fixture conditions, not the normal live prepared authority protocol. Independent anchor requirements remain: separately protected current head, authenticated sequence and exact predecessor, independent retained evidence, explicit administrative restore boundary; immutable archive alone insufficient. No anchor vendor or live provisioning selected. No production configuration/schema/credentials/UI/filename/manual/deployment changes. CI pending. Next implement independent anchor comparison prototype with restore of the witness itself, pending anchor transition and failure-domain tests; hosted H1–H7 remain open.

### 13D6X — independent witness anchor candidate — 2026-12-09
13D6W 43ff8f80457d51e8ea00cd893c6aa1f56fffb167 passed Backend CI 48230044064, Workers 48230043973 and SQL 48230044113. Add shared canonical witness head/chain validators and unregistered separate transactional anchor, exact fixed-epoch head and pending successor. Anchored adapter matches both records, prepares anchor FIRST then witness (before any operational write), advances witness FIRST then anchor, checks both persisted records and returns only existing non-dispatchable results. Mismatches, unavailable/corrupt state or uncertain transitions stop; no automated repair, rollback, expiry, epoch bump or initialization. Six SQLite tests model separately retained anchor, coordinated restore of witness plus three operational records, competing preparation, lost anchor/witness prepare/advance acknowledgments, missing/corrupt/foreign anchor and explicit all-domain restore limitation. Anchor is the final trusted root, not proof of independent hosted administration; restoring anchor too defeats local detection. All consumers must use the adapter, exclusive access remains required, and matching snapshots cannot provide atomic cross-store fencing or real remote cessation. No live provider or service selected. CI pending; next compose anchored adapter with actual synthetic checkpoint application and verify per-store interruptions and restoration of all non-anchor domains. No production configuration/schema/credentials/UI/filename/manual/deployment changes. H1–H7 remain open.

### 13D6X1 — target lost anchor preparation acknowledgment correctly — 2026-12-09
13D6X b5dc777827dd0e52dd9ff3a33522ad595abf39c0 passed Workers 48231788486 and SQL 48231788530; Backend CI 48231788468 failed on Node 22.x and 22.18.0 at the anchor prepare loss regression (null pending successor). Root cause: one-shot fault was armed before the adapter's consistency observations, whose identical-byte read/write transaction consumed it before anchor.prepare. Correct the test by wrapping anchor.prepare and arming the postcommit fault only at that boundary; assert exactly one invocation and retain all persisted pending/restart/no-repair checks. No production or candidate implementation change. CI pending; do not advance 13D6Y until validated. Hosted gates remain open; UI/manual unchanged.

### 13D6Y — five-store anchored synthetic checkpoint composition — 2026-12-09
13D6X1 48741fb126cb311c6085189b94d297d5136a2d23 passed Backend CI 48234783170, Workers 48234783159 and SQL 48234783080. Add unregistered composition helper using existing anchored witness and guarded checkpoint application, five distinct port references, only diagnostic inspect and quarantine application exposed. Five additional SQLite regression cases verify exact mutation order anchor prepare → witness prepare → execution freeze → admission quarantine → journal update → witness advance → anchor advance, matching pending records at every changed operational write, stale coordinated non-anchor restore across reopen, postcommit lost acknowledgments at all seven boundaries, held anchor prepare contention and anchor drift after execution freeze. No automatic repair, resume, release, reinitialization or real provider grant. Distinct port objects/files are a fixture prerequisite, not proof of physical independence. Existing exclusive-access assumptions remain, including all ordinary operations and restore writers; matching snapshots cannot provide atomic distributed fencing. Anchor independence, hosted cessation and all H1–H7 remain open. No production configuration/schema/credentials/UI/filename/manual/deployment changes. CI pending. Next private local workerd/SQLite five-object runtime fixture with restart, interruption and no-bypass checks; do not infer hosted guarantees.

### 13D6Z — private five-object local Worker runtime integration — 2026-12-09
13D6Y 18af82aa7bb721a74eac69a65350fb51967dfd36 passed Backend CI 48235610294, Workers 48235610292 and SQL 48235610358. Add CI-only Worker with five named SQLite record objects per synthetic group and a private coordinator object. Initial actual candidate authority/journal/ledger records derived in scratch cells; explicit seed only. Existing five-store composition runs via fixture-only RPC read plus exact CAS, durable SQLite transactionSync/sync; all mutation paths held by fixture coordinator and pending equality asserted before operational changed writes. Tests cover exact planned successor, duplicate provision, missing/corrupt state, held anchor prepare and competing caller, postcommit lost acknowledgments at all seven boundaries, execution transaction rollback, restore of all non-anchor records while anchor retained, runtime restart, rejection of reapplication and unregistered mutation actions. Faults target changed bytes only, not identical-byte observations. Five named objects in same local runtime are NOT independently administered hosted domains; fixture read/CAS is not a general transactional or atomic distributed protocol, local busy guard is not durable multi-owner fencing, and no real provider or ordinary authority/ledger API is exposed. No hosted proof, automatic repair/release/retry, production config/schema/credentials/UI/filename/manual/deployment change. CI pending. Next consolidate local acceptance and stop expanding synthetic trust roots; assess scoped read-only hosted inventory and independent witness/provider cessation feasibility before any live trial. H1–H7 remain open.

### 13D7 — consolidated acceptance and scoped hosted discovery — 2026-12-09
13D6Z 6e45ffd5159bcb51ac887a4f5dde291b6a68062b passed Backend CI 48237162514, Workers 48237161885 and SQL 48237161750; exact anchored checkpoint runtime success log verified. See [consolidated local acceptance and hosted readiness](hosted-readiness-13d7.md). L0 passes locally. H1 partial: scoped read-only Cloudflare metadata establishes existing target and reviewed compatibility flags but not deployment/source parity or gates; no matching DO binding established. Supabase target identity unconfirmed, no DB query; B2 and independent anchor/cessation unverified. H2–H7 not accepted. Detailed live metadata excluded from public repository. Stop synthetic trust-layer expansion; establish exact target identity and private provenance evidence before any separately authorized hosted trial. No production mutation, UI/manual change or deployment.
