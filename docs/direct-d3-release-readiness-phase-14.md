# D3 release readiness — phase 14: durable admission attempt and outcome rehearsal

## Goals and decisions
Continue from verified Phase 13 commit 94c435486726b1f16d0de6e8d024910fa2b9c577. Add a synthetic transaction extension to the unused Phase 11 fixture, not an application migration, executable authority, reconciliation RPC, or dispatch adapter. Preserve the original fixtures and all capability gates. Use the attempt UUID as the paired logical commit UUID only in this fixture; actual ID allocation and authenticated receipt provenance remain unresolved.

## Specific cause / before and after
Phase 13 distinguishes unknown from structurally committed/rejected references, but no durable record guarantees commit/rejection exclusivity. A missing response or missing lookup must not be treated as a rollback. The proposed fixture separates immutable submission from terminal resolution. One terminal row per attempt and reciprocal deferred FK constraints bind a committed terminal to the exact paired commit and both Phase 11 projections. A final rejection cannot satisfy the committed-terminal FK. Both directions are required at transaction end.

| Concern | Before | Synthetic rehearsal |
|---|---|---|
| Attempt identity | In-memory proposal digest | Immutable submitted record and exact tuple |
| Unknown outcome | Pure observation replay | Missing terminal reads unknown |
| Commit vs rejection | Conflicting references held | Terminal PK plus reciprocal deferred FKs |
| Paired commit | Phase 11 shared ID | Exact submitted attempt binding |
| Stale proposal | Structural digest check | Locked sequence and epoch checks in Phase 11 function |
| Restart/reconciliation | Unresolved | Read-only lookup contract; restart not tested |

## Architecture
```mermaid
flowchart LR
 S[Immutable submitted attempt] --> L[Shared budget / attempt locks]
 L --> C[Paired commit plus both projections]
 L --> R[Final rejection tombstone]
 C --> T[Single immutable terminal]
 R --> T
 T --> F[Reciprocal deferred FK checks]
 F --> Q[Read-only exact outcome lookup]
 Q --> D[Execution disabled]
```

## General and specific logic
- Load original Phase 11 fixture in a fresh private Unix-socket PostgreSQL 16 cluster, then add this extension only when the base fixture contains no operations, commits, projections or nonzero meter. No connection args, real data, provider access, actual credentials, or application schema. Reuse exact prerequisite and isolated startup structure. Prior source is unchanged.
- Submission binds attempt UUID, supplied proposal/identity/expected/next digests, fixed membership revision, object/organization/physical identity, synthetic actor/session, operation/request, transition and both expected next sequences/epochs. Check existing fixed membership and exact physical scope under shared lock. The fixture does not recompute the Phase 13 digest or authenticate actor/session, object/namespace histories or actual request. Object epoch fixed at 1 as in Phase 11. Stale heads can be submitted but cannot be resolved as committed through the append function. No automatic repeat or resubmit.
- Terminals: PK attempt_id and outcome committed or rejected-final. Generated committed_id equals attempt only for committed. Deferred FK requires its matching paired commit. The commit row gets a generated required_attempt_id (null only for namespace barrier) with exact composite deferred FK to the submitted tuple and deferred FK to committed terminal. Existing paired projections remain required by Phase 11 reverse FKs. Therefore a committed terminal without commit, commit without submission, or commit against a rejection tombstone is expected to fail at transaction end. No SQL DDL can establish true provider outcome; direct fixture-owner writes are not an operational interface. No new grants or live routes.
- Resolution uses shared budget lock then exact attempt row; the append function rechecks namespace/object locks and sequence/epoch. This synthetic lock order depends on all fixture writes following the budget lock; real application lock graph unverified. One terminal transition allowed, no automatic rejection on append failure. An explicit terminal rejection is synthetic and never inferred from missing state. Submitted-but-unresolved row survives rollback of later resolution. Lookup exact attempt/proposal returns only committed, rejected-final or unknown, no evidence authenticity or dispatch/retry decision. Real lookup must verify authenticated authoritative state and receipt content and avoid stale reads. A recovered committed dispatch never authorizes replay of provider request.
- Two observed-blocking race cases, commit wins and rejection wins; stale resolution rejected with 40001. Additional cases duplicate submission, wrong digest, stale proposal, explicit resolution rollback, bypass of resolver against rejected or absent attempt and committed terminal without pair. Existing fixture meter counts operation, commit and projections; extension adds one unit per submitted and resolved row. Expected namespace A 8 and B 5 synthetic units; not actual infrastructure accounting.
- No provider-side send marker, single-use handoff, actual crash/restart recovery, historical lineage, paired closure, namespace-wide issuance or independent provenance implemented. The extension is a narrow synthetic fixture, not a production design approved for migration.

## Implementation sequence
1. Run all pending rehearsals on supported isolated PostgreSQL 16 and Phase 10 plus project tests on supported Node. Verify actual deferred FKs, concurrency, rollback, and authoritative read behavior across restart; do not infer success from source checks.
2. Design real immutable attempt submission, terminal exclusivity and authenticated lookup bound to the locked joined planner, all credential lifecycle and membership changes and actual actor/session. Establish global ID space and accounting, provenance and authoritative namespace overlap resolution.
3. Review durable single-use dispatch handoff and unknown-send recovery separately. A committed admission is not a dispatch commit; a recovered dispatch commit is not permission to send again. No raw HTTP fallback, automatic retry, cleanup exception or live integration before actual evidence and durability.
4. Independently validate all deployed writer paths, provider exclusivity and issuer before operational activation.

## UI / manual / release
No UI or manual change. No live migrations, credentials, real database changes, provider calls or deployment. Release NO-GO. PostgreSQL compilation and runtime execution pending.

## Executed source verification
Re-fetched committed files at 267612983220dd674d22a243d40fa7b9cfdfcd46 (SQL blob fb442918f237d32b11cf15d8509440a2e9b225a9, runner blob 4abe0e3609478d95db256c6ada8212b5e0aec3d7). Seven source assertions passed: isolated guards, exact attempt binding, reciprocal deferred terminal/commit constraints, unknown lookup, both observed-blocking race scenarios, rollback assertions and no application writes/grants. Expected synthetic meter totals independently reconciled: namespace A 2 submissions + 2 terminal records + 4 paired-admission rows = 8; namespace B 3 submissions + 2 terminal records = 5. Local environment inspection confirmed UID 0, Node 22.16.0 and no initdb, pg_ctl or psql on PATH. Shell execution, SQL compilation, actual deferred checks, concurrency, restart recovery, full runtime suite and authoritative provenance remain unverified. All eleven backend capability flags remain false. No operational adapter or deployment.
