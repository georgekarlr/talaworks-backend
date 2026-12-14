# D3 release readiness — phase 36: signed full-manifest persistence rehearsal

## Verified baseline
Backend CI run 49372727911 on 1707e5498fcf0bb7e22a8a51860d12eae5cd0c11 passed 546/546 tests on each Node matrix entry, all six PG16 suites, including TypeScript canonical bytes, persisted vectors and post-restart recovery replay.

## Goal and decisions
Exercise a real test Ed25519 signature and nonempty mixed-lane joined manifest across the disposable PostgreSQL boundary. Use a separate one-revision synthetic stream anchored at a real test-key genesis, never append to the older placeholder-signature chain. Reuse the exact previously passing joined fixture by extracting it into a shared test module. No private key persists. Independent fixture input (public trust, complete registry, joined transcript and synthetic clock) is kept in a private temporary file for readback, not obtained from persisted record. PostgreSQL verifies only byte integrity and bound metadata, not signatures or full manifest semantics; actual TypeScript verification is required before submission and after restart.

## Before / after
| Concern | Before | New rehearsal |
|---|---|---|
| Signature | Placeholder string | In-memory Ed25519 test key |
| Manifest | Empty | Fully replayed mixed-lane joined namespace |
| Predecessor | Synthetic revision 2 | Independently pinned test-key genesis |
| Snapshot | SQL digest placeholder | Actual joined snapshot digest, externally provided synthetic generation |
| Persistence | Existing synthetic stream | Separate immutable signed genesis attempt and atomic first revision |
| Readback | Reference recovery | Exact persisted bytes and full signature/manifest replay |

## Architecture
```mermaid
flowchart LR
 J[Shared mixed-lane fixture] --> V[Joined signed candidate review]
 V --> P[Exact publication bytes]
 A[Independent public trust and joined input] --> V
 P --> S[Separate private SQL stream]
 S --> R[Restart and readback]
 A --> T[Full joined signature verification]
 R --> T
 T --> D[Reference recovery only]
```

## Specific logic / sequence
1. Extract the existing green joined test fixture without duplicating it. Preserve both existing tests and add one test invoking the previously unexercised joined publication attempt composition. Use its actual derived joined snapshot digest and a synthetic generation of one.
2. Test-only CLI prepares exact signed record and proposal bytes using existing joined review and Phase 28 preparation. Store only the independently pinned public input, not private key. Read back actual persisted bytes, compare exact proposal and record, reconstruct signed record, re-run full joined verification against the independently retained genesis pin and registry/snapshot. Replay lost-response recovery from actual DB reference; reject changed signature. No production signing or auth service.
3. Separate private schema in existing disposable cluster, one fixed genesis and candidate revision. Immutable anchor, attempt, record; exact attempt/record FK, monotonic one-step head, deferred orphan prevention; lock anchor then head, compare predecessor and synthetic validity window, atomic record and head. SQL parses metadata and hashes raw bytes; no real signature verification or canonical encoding enforcement in SQL, no actual registry/journal rows or generation CAS in this separate stream. Snapshot digest pinned as a reference, not independently recomputed in SQL. Fixture owner remains privileged. No global allocator across both independent fixture streams, no rejection tombstone or real retention policy.
4. Run new extension after all existing baseline assertions: mismatch/expiry/rollback, successful publication, stale duplicate denial, immutable rows, controlled restart, full persisted byte comparison and actual TypeScript signature/manifest recovery. Distinct one-revision rehearsal supplements rather than replaces the multi-revision CAS and race tests.
5. Automatic CI verifies the new commit; source verification only before observed logs. Local PG16 and supported Node unavailable. Next: multi-revision full signed persistence with independently derived historical snapshot and generation, exact all-domain allocation, independent trusted head advancement and actual clock/authority before any application integration.

Existing UI/manual unchanged; all eleven guards false. No live migration, deployment, credential or provider operation. Release NO-GO.
