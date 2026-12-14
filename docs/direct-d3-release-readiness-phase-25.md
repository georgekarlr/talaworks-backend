# D3 release readiness — phase 25: persistence audit and authoritative publication boundary

## Goals and decisions
Continue from 84e8dc1296d40af629c1c563f707dc00f678c738. Prioritize verification over adding operational modules. Source-review the Phase 14 reverse admission constraint and Phase 24 checkpoint/rotation fixture; correct discovered gaps, prepare negative regressions, and supply one fail-closed local verification command for six synthetic transaction runners. Preserve existing manual-only CI workflows; no automatic workflow trigger or deployment. PostgreSQL and supported Node remain unavailable locally; do not represent prepared SQL as executed.

## Cause and before / after
| Concern | Before | Fixture hardening |
|---|---|---|
| Committed terminal | FK to any shared commit UUID | Reverse FK to unique paired required_attempt_id only |
| Barrier UUID collision | Barrier could satisfy reverse FK | Atomic negative regression tests barrier plus terminal |
| High-water update | Exact FK, publisher CAS | Trigger also requires exact next revision and predecessor |
| Unpublished revision | Direct fixture-owner insertion possible | Deferred constraint trigger requires publication by transaction end |
| Head deletion | Mutable singleton | Delete/truncate rejected |
| Verification | Separate runners | One fixed-list aggregate runner, reports failures |

## Architecture
```mermaid
flowchart LR
 A[Committed attempt] --> P[Exact paired commit FK]
 B[Namespace-only barrier] -. rejected .-> P
 S[Coherent synthetic snapshot] --> C[Checkpoint publication CAS]
 C --> R[Immutable revision]
 R --> H[Next-only high-water transition]
 R --> D[Deferred publication check]
 H --> D
 V[Manual nonroot PG16 runner] --> T[Six isolated fixture rehearsals]
```

## General and specific logic
- Phase 14 terminals now reference commits.required_attempt_id, uniquely constrained and generated NULL for namespace-only barriers, rather than any commit_id. Existing reverse exact attempt FK and terminal FK remain deferred. PostgreSQL permits multiple NULLs in that unique constraint; barrier commits stay outside paired attempt references. Negative regression constructs a barrier and a fabricated committed terminal for existing unresolved attempt 5 inside one transaction, expects 23503 at commit, and checks no barrier, terminal or meter residue. This closes the identified reverse-reference gap, not a full cross-domain UUID reservation protocol. A standalone barrier may still collide with a pending attempt UUID and block its eventual commit; future integrated global allocator must prevent this. Phase 16 still loads Phase 14 fixture, so it inherits the narrower FK.
- Phase 24 next-only high-water trigger checks revision increment and exact predecessor record; reject delete/truncate. Deferred constraint trigger on inserted checkpoint revisions requires high-water to cover that revision by commit; multiple sequential publications in one transaction can leave prior revisions covered. Negative regressions expect 23514 on direct rollback or orphan revision and 42501 on deletion, preserve head revision 2 and no revision 3. Existing publish function still checks generation/count/synthetic digest under budget lock and publishes atomically. Fixture-owner privileges, direct budget alteration, arbitrary synthetic digest, authentic signing and true monotonic external trust are not solved. Neither trigger proves externally current data. No SQL has been compiled or run here.
- Aggregate runner accepts no arguments, checks existing PG16/nonroot prerequisites before running, syntax-checks the six fixed runners, invokes each sequentially with cleared environment except PATH/LANG, reports each outcome, exits nonzero if any fails. Does not install dependencies, take connection strings, run deployment or contact a real provider. Existing CI manual final-product policy unchanged.

## Authoritative publication design boundary (not implemented)
1. Reconcile complete authoritative registry and transaction histories with Phase 23 coverage and full joined replay. Derive canonical manifest and append-only predecessor proofs, including outstanding attempts and historical evidence; do not substitute Phase 24 synthetic JSONB digest for Phase 22 signing bytes.
2. Read coherent snapshot under documented transaction isolation; capture registry head, complete manifest, high-water revision/digest and generation. Independent verifier/signer checks full history outside write transaction. Pinned key, trusted clock, external nonrollback current head and actor/session provenance must come from authenticated independent sources.
3. Publish only after locking budget/registry then stream and namespace rows in stable order, checking snapshot generation and all canonical references again, and verifying exact signed candidate/expiry/key provenance. Atomically insert immutable revision and advance current head. No network or provider I/O inside database transaction. A missing response is unknown: exact read-only reconciliation, no auto-resubmit, no authority from a recovered result. Must define independent durable trust pin update and recovery protocol; database CAS alone is insufficient.
4. Before further implementation, execute all pending PostgreSQL rehearsals and full joined/runtime suite; resolve any actual compile, race, rollback, crash/restart and coverage defects. Complete registry domains, namespace overlap, atomic rotation representation, reserved-unused operations, historical prefix retention, accounting, exact cleanup-spend and independent drainage proofs. No operational activation.

## Verification and environment
Local Node v22.16.0: 72 existing isolated tests rerun, 72 passed, 0 failed; strict TypeScript 5.8.3 no-emit passed on those modules and tests. No new Node code. Aggregate Bash syntax passed, argument rejection exit 64, preflight exit 2 because UID 0 and initdb/pg_ctl/psql absent. No database started. Existing Phase 24 runner and prerequisite source hashes were verified locally. All new SQL and modified SQL runner scenarios are source-reviewed only, not compiled/executed; all six actual database runner results pending. Full joined composition/build not executed, Node below project minimum 22.18.0. Existing manual CI cannot be dispatched through available connected actions; no CI run claimed. Run manually from a clean backend checkout as a nonroot user with PostgreSQL 16 binaries on PATH:
```bash
bash scripts/test-disposable-d3-persistence.sh
```
Run supported Node project tests separately with locked dependencies and isolation, as documented in the existing backend CI. No live credentials, real database writes or provider request.

## UI / manual / release
Existing UI and user manual unchanged. No application route, capability guard, live migration, deployment or credential change. Release NO-GO.

## Final exact-source verification
Seven source checks passed: paired-only reverse FK, barrier collision regression, monotonic high-water predecessor, deferred publication, checkpoint negative regressions, fixed-list aggregate runner and unchanged gates. Eighteen locally rerun module/test blobs matched candidate tree. Aggregate runner and modified checkpoint runner Bash syntax passed against exact blobs 2760e4749a2e2db4fd9ea62ac3c0ca00d833daac and 145395c823fd0186074382a6571fcf3f690ecfbc; prerequisite blob db027381aecf769e3a1032d0b6ae338984d3a3fc. Modified admission runner and both SQL files source-reviewed only; no PostgreSQL execution. Existing manual CI workflow blobs unchanged. All eleven backend flags remain false. No full project, database or joined integration result is claimed.
