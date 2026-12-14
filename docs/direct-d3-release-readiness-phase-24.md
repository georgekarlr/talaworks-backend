# D3 release readiness — phase 24: durable global registry and checkpoint rehearsal

## Goals and decisions
Continue from f50ea98e6d92f9b92332b8ef44f102b46985d209. Prepare an independent disposable PostgreSQL 16 fixture for global allocation, snapshot-pinned checkpoint CAS, atomic root rotation, barrier and synthetic dispatch references. Use one conservative shared budget row as the entire mutation lock; this is deliberate serialization, not a production lock graph or throughput design. Scope the SQL registry to namespace/object/root/rotation/barrier/dispatch claims, not the complete Phase 22/23 registry. Do not connect a live database, issue a signature, grant transport authority, or apply migrations.

## Cause and before / after
Phase 23 derives expected references from supplied histories but cannot enforce persistence, atomicity or publication order across competing transactions. This fixture prepares a database-enforced subset.

| Concern | Before | Synthetic fixture |
|---|---|---|
| Global UUID / physical object | Pure review | Global PK and partial physical unique index |
| Current checkpoint | Supplied pin | Immutable revision chain and exact high-water FK |
| Candidate snapshot | Caller reference | Generation, count and exact synthetic snapshot digest rechecked under lock |
| Rotation | Separate journal events | Immutable group and two mandatory exact projections |
| Old-root dispatch | Pure chronology | Active-root and barrier check under same lock |
| Recovery | Supplied history | Exact read-only committed-reference or unknown lookup |

## Architecture
```mermaid
flowchart LR
 L[Shared fixture budget lock] --> A[Immutable global claims]
 L --> R[Root rotation / barrier]
 R --> E[Exact retirement + registration projections]
 A --> S[Coherent synthetic snapshot]
 E --> S
 S --> C[Checkpoint CAS]
 C --> H[Immutable revisions + high-water]
 H --> Q[Read-only lookup]
 Q --> D[Execution disabled]
```

## General and specific logic
- Fresh named private Unix-socket-only cluster, unprivileged role fixture, PG16, guard rejects application schema, prior fixture schema and nonlocal connection; no connection parameters or inherited PG environment. Six relations: budget, claims, rotations, root_events, checkpoints, high_water. Immutable update/delete/truncate triggers on history tables and revoked PUBLIC schema/table/function access. The fixture owner can still invoke internal helpers or bypass functions; this is not an application ACL/role proof. Namespace UUID self-reference, typed owner FK for dispatch/rotation, unique namespace/physical digests, global ordinal cap 4096. All mutation functions use one shared budget row lock, including absent namespace allocation and publisher. Generation increments per allocation (rotation two) in same transaction. No byte quota or actual global allocator.
- Rotation requires exact current namespace journal sequence, no barrier, active old root. Allocate rotation ID owned by old root and new root ID; write group and retire/register events at adjacent positions. Deferred reverse FKs pin both exact projections, forward FK pins namespace, unique rotation/kind forbids extra projections, unique root/kind prevents duplicate registration/retirement. Missing registration injection should fail at commit and roll back all allocations, generation and first projection. Old roots and dispatch references retained. Synthetic dispatch allocation checks root and barrier under lock; no provider send or permission. Registry is a narrow fixture, not actual credential lineage, role binding, all writer/attempt/receipt coverage or evidence.
- Snapshot SQL stable single statement hashes synthetic JSONB arrays of exact claims, root events, rotations and generation using built-in SHA-256. This is not Phase 22 canonical manifest or signature validation. Genesis revision 0 and exact revision/digest predecessor FK; high-water references immutable checkpoint. Publication locks budget then high-water, compares expected revision/digest and exact current snapshot generation/count/digest, appends immutable revision and CAS high-water together. Fault after immutable record insert and explicit rollback are prepared. No signer, public-key verification, real authoritative trust or network I/O. Independently signed checkpoint verification and authoritative read must be integrated later. Candidate record digest is synthetic. Lookup exact checkpoint revision/digest or rotation tuple returns only committed-reference or unknown, never an execution grant or inferred rollback.
- Eight observed-locking races prepared: cross-namespace UUID collision, physical alias collision, competing publishers, rotation before old-root dispatch, dispatch before rotation, competing rotations, barrier before rotation, and allocation invalidating a blocked checkpoint publisher. Each waits for first backend idle in transaction and second blocked by that backend before first commits. Also wrong namespace, missing rotation projection deferred failure, stale snapshot, stale checkpoint, publish fault, explicit rollback, immutable history and controlled restart with fsync/synchronous_commit enabled. Expected final 16 claims/generation, 9 root events, 3 rotations, 1 dispatch reference, 3 checkpoint rows including genesis, head revision 2. Counts are expectations, not measured results. Controlled restart is not abrupt crash/power-loss proof.
- Actual all-domain global registry allocation, reserved-unused identities, atomic submission/receipt/handoff order, complete credential lineage, membership, historical snapshot retention, signed manifest equivalence, authoritative high-water isolation, lock graph, independent evidence and provider exclusivity still unresolved.

## Implementation sequence
1. Prepare isolated SQL and runner, verify exact committed text and available syntax/preflight checks. Execute on supported nonroot PG16 environment; validate actual deferred constraints, lock ordering, error codes, rollback and restart. Fix defects before extending.
2. Run all earlier pending PostgreSQL rehearsals and full supported joined Node suite, reconcile actual Phase 22/23 digest and identity domains and atomic rotation representation.
3. Design authoritative publisher read and CAS with authenticated independent trust, complete historical coverage and real signature verification. Review exact cleanup-spend and drainage/attestation separately, no operational mounting.
4. End-to-end independent validation and explicit release approval before activation.

## Verification / UI / release
SQL and runner prepared, not compiled or executed against PostgreSQL. No claim of passing races or restart. Local UID 0, PostgreSQL executables unavailable; Node v22.16.0 below project minimum 22.18.0. No new Node code in this phase; existing 72 isolated tests rerun, 72 passed, 0 failed. Strict standalone TypeScript no-emit also passed on those exact modules and tests. Existing UI and manual unchanged. All eleven backend capability guards must remain false. No live database writes, migration, credential changes, provider requests or deployment. Release NO-GO.

## Executed final source and environment checks
Eight source-structure assertions passed (guard, identity, rotation constraints, checkpoint CAS, lock-race preparation, rollback, restart, disabled boundary). Local Bash syntax check passed for exact final runner blob ad3633d34aebf4c4de9fd6d953929b6612b7e966 and prerequisite blob db027381aecf769e3a1032d0b6ae338984d3a3fc; argument rejection returned 64 and preflight returned 2 (missing initdb, pg_ctl, psql and root UID). No cluster started. SQL blob c53d7a011ac683c1288b3b3e9be49694ad8b6067 source-reviewed only, not compiled. Existing 72 isolated Node regression tests rerun and strict TypeScript check passed; all 18 local module/test blob hashes match the candidate repository tree. All 11 flags verified false. Full joined composition and supported project verification remain pending. Final runner adds stale same-count snapshot digest and wrong predecessor cases, competing rotations and a blocked publication losing to a new allocation. No real DB concurrency, rollback, or restart result is claimed.
