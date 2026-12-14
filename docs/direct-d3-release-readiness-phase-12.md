# D3 release readiness — phase 12: credential lifecycle transaction rehearsal

## Goals and decisions
Continue from bff5b8425ad49a2f42886858a3100a0ca8e24180. Prepare a separate synthetic PostgreSQL 16 fixture for absent namespace creation, atomic key rotation, late token observations and descendant closure. Keep Phase 11 paired-event fixture, Phase 3/9 closed catalog rehearsals and all existing application transports unchanged. The fixture uses only synthetic digests and IDs; it is not credential custody or an operational authority.

## Specific cause and before / after
The Phase 8 replay model preserves old generations but does not demonstrate transactional rotation or serialization against dispatch. Phase 11 exercises paired writer commits, not credential ancestry. A namespace must be locked even if its row has not been created; otherwise two competing inserts may represent one physical coverage domain. Retiring a root cannot erase uncertain prior issuance or already-issued descendants.

| Concern | Before | Synthetic rehearsal |
|---|---|---|
| Absent namespace | External resolver | Existing singleton lock and unique namespace/coverage digests |
| Key rotation | Two logical events | Retirement and registration in one SQL transaction |
| Late issuance | Pure replay | Append observation after rotation or barrier |
| Descendant dispatch | Model ancestry | Exact parent chain, original root state, namespace epoch |
| Token closure | Structural references | Child-before-parent check and separate unusability/inventory references |
| Failed rotation | Model rejection | Rollback old retirement, event and synthetic meter |

## Architecture
```mermaid
flowchart LR
 A[Competing fixture sessions] --> B[Existing budget lock]
 B --> N[Namespace creation or existing namespace lock]
 N --> H[Sequence and epoch check]
 H --> R[Atomic root rotation or lifecycle append]
 R --> D[Exact ancestry and descendant closure]
 D --> E[Immutable event journal]
 E --> M[Synthetic namespace meter]
 M --> C[Commit or rollback]
```

## General and specific logic
- Fresh independent local cluster, no connection args, Unix socket only, stripped PG environment, PostgreSQL 16 non-root prerequisites. Named tw_lineage_fixture database, fixture session/current user, absence of application schema and existing fixture schema. Reuse Phase 11 startup and observed-blocking runner structure; no CI or migration registration. No live namespace creation. A globally unique synthetic coverage digest tests only exact collisions, not overlapping provider scopes.
- Narrow transfer-only root/account/bucket-token/writer ancestry, fixed synthetic object membership; no multipart/session/provider ID, other credential roles, real surface authorization, actual dual-journal writes, real evidence or quota. Global record ID, exact namespace/parent-kind FKs, append-only event history, one barrier. Lifecycle checks in fixture function, not complete DDL state enforcement. Root generation history preserved. No auto reopen or expiry-based closure.
- Existing singleton budget lock before namespace lookup, including absent creation, and namespace row lock before expected head validation. Rotation calls retirement then registration inside the same SQL transaction; second insert collision must undo first event and meter. Dispatch requires entire ancestor chain issued and original root active. A dispatched/uncertain token may be observed issued after retirement or barrier; never-dispatched requires revocation/exclusion references, not timeout. Closing token requires outcome/drain/unusability/inventory refs and no outstanding direct children. All refs are synthetic and not authenticated. Only lifecycle review, not a permission or proof.
- Prepare three concurrent races requiring actual blocked second session: same absent namespace creation, rotation wins against old-root dispatch, barrier wins against descendant dispatch. Reject stale second heads (40001) and fresh dispatch (42501). Additional cases exact coverage collision, rotation second-insert rollback, late account issuance after rotation, late bucket token issuance after barrier, premature parent closure, missing unusability reference, old-root ancestry rejection. Final exact event/node-derived meter counts. No real credential or provider mutation.
- Synthetic meter counts node/event inserts, not actual byte quota, shared allocation or retention. Prior paired journal transaction fixture is intentionally separate; future integration must bind namespace and object commits together. Actual namespace overlap, canonical membership, multipart descendant closure, reverse race cases, rotation versus barrier, session and actor binding, atomic paired closure, crash recovery, authentic evidence and operational trust remain unverified.

## Step-by-step next implementation
1. Run Phase 3, 5, 9, 11 and 12 rehearsals in supported isolated PostgreSQL 16 and pending runtime suites under supported Node; confirm actual SQL compilation, race observation, constraint failure and rollback.
2. Resolve trusted namespace equivalence, historical roots and actual credential/session custody; design real global accounting and complete retention. Add reverse ordering and multipart/paired closure fixtures; bind all event sequences to durable transaction identity, including namespace-only observations.
3. Design an inactive durable admission adapter interface with explicit commit outcome unknown, no fallback or automatic retry; require real authenticated evidence and membership before any integration. No live mount or provider calls.
4. Independently review all writer paths, exclusive custody and issuer only after real evidence, provider guarantees and database tests. BYOS remains unavailable without proven external writer exclusion.

## UI / manual / release
Existing UI and user manual unchanged. No live migration, provider request, credential change, activation or deployment. Release NO-GO. PostgreSQL tests prepared, not executed.

## Executed source verification and correction
Re-fetched the committed fixture and runner at 3617839e1815ecffe45f8a487d5a12cb02ecb7eb. Seven source-structure assertions passed on the final proposed texts: isolated guard, absent creation lock and uniqueness, two-event rotation and failure test, ancestry and descendant checks, three observed-blocking race cases, late issuance observations, and no application writes or grants. Qualified the digest-list column to avoid a potential PL/pgSQL variable-name collision; final closure assertion fails on missing state rather than silently treating NULL as closed. Independently reconciled expected synthetic meter totals: namespace A 10 events + 4 nodes = 14; namespace B 17 events + 5 nodes = 22. These are source-derived expected totals, not database results. Actual local environment inspection: Node 22.16.0, UID 0, initdb/pg_ctl/psql unavailable on PATH. No SQL compilation/execution, no actual database race or rollback, no full runtime suite. All eleven capability guards remain false. The shell runner is still a prepared fixture; local execution of its syntax and prerequisite branches is not claimed here.
