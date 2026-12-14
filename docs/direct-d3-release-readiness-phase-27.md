# D3 release readiness — phase 27: joined historical checkpoint review

## Goals and decisions
Continue from a500988d9fefe2126dc1d0c48fb80a7d312cbfbb (Phase 26 verified on stage-1; prior response was interrupted). Close the namespace issuance replay gap in the historical candidate core and prepare a shared joined projection derivation for both current and historical signed checkpoints. No signing service, publishing port, durable CAS, provider I/O or application integration. Existing manual CI policy unchanged.

## Cause and before / after
| Concern | Before | Review change |
|---|---|---|
| Namespace issuance transaction | Registry/reference checks only | Full Phase 20 binding review for predecessor and candidate |
| Send position | Prefix and bounds | Also check credential retirement, barrier and exact dispatch chronology |
| Issued/close reference | Inventory coverage | Require preceding matching outcome |
| Namespace proposal | Receipt shape | Match exact namespace commit digests |
| Joined digest | Caller-supplied in Phase 26 core | Prepared joined composition derives from replay |
| Projection derivation | Current-checkpoint inline logic | Shared derivation for both paths |

## Architecture
```mermaid
flowchart LR
 B[Prior joined inventory] --> J[Shared joined projection derivation]
 A[Candidate joined inventory] --> J
 J --> P[Exact registry coverage and manifest]
 P --> H[Historical prefix and signature review]
 H --> N[Full namespace issuance replay]
 N --> D[Candidate references only / execution disabled]
```

## General and specific logic
- Preserve Phase 26 predecessor pin, signature, allocation, request, observation and handoff prefix checks. After those checks run existing full namespace issuance review on each predecessor and candidate projection. Derive its lane-specific inventory checkpoint from the same supplied inventory whose combined checkpoint was validated by coverage. Require the same chronology head. This catches invalid namespace commit binding and chronology even when the snapshot is internally hash-consistent and signed. No new authority or actual timing proof.
- Four new executed regressions sign invalid candidates with synthetic Ed25519 keys: send boundary after original root retirement, issuance observation at/after its issued commit, fabricated next commit digest in a newly recorded proposal, unresolved handoff despite issued/close records. All are rejected. Historical signature and append-only checks are preserved.
- Prepared joined composition extracts the existing Phase 23 projection derivation into a shared function, takes full joined transaction inventory snapshots for both predecessor and candidate, runs the full Phase 21 review, derives physical identities, member identity digests, projections and joined digests, then calls the hardened Phase 26 review. Current checkpoint coverage uses the same derivation. Exact top-level shape and bounded decoded input retained. Two mixed-lane integration cases prepared (valid derived genesis and correctly signed false joined digest); not executed/typechecked in this environment. The isolated historical core remains partial for the paired lane and must not be treated as a complete joined authority.
- No trust acquisition, real global allocation, signed publication transaction, independent clock, high-water pin or crash recovery is implemented. No actual provider outcome or token drain proven. No reservation-state or membership-transition protocol change.

## Implementation sequence
1. Execute isolated core tests and strict standalone typecheck; verify committed source hashes.
2. Execute prepared joined composition tests and all earlier joined suites in supported full repository environment. Resolve runtime/typecheck defects; do not treat source preparation as verification.
3. Execute the six pending isolated PostgreSQL 16 rehearsals. Reconcile full canonical signed record bytes, generation, exact historical snapshots and independently trusted predecessor with durable atomic publication and recovery. Do not introduce network calls inside the transaction.
4. Review all writer paths, evidence provenance, exact cleanup spend and independent trust pin update before any authority or release approval.

## Verification and release
Local Node v22.16.0: 84 isolated tests passed, 0 failed (80 earlier tests plus four new signed namespace failure cases). Strict TypeScript 5.8.3 standalone no-emit passed on 20 isolated source/test files. Exact modified tested blobs: historical core bd410b2aa57f5897feada5ba5ecd5d93d1d0382b and tests 3a46c1f57f612bf54b54062119bc178aafa971c6. Joined composition and two prepared integration cases not run/typechecked; full joined dependency chain not available locally. PostgreSQL tools unavailable, UID 0, Node below project minimum 22.18.0. No SQL, full supported project build or deployment. All eleven capability guards remain false. Existing UI and user manual unchanged. Release NO-GO.
