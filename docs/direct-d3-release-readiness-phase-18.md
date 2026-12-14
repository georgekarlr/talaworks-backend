# D3 release readiness — phase 18: shared commit chronology review

## Goals and decisions
Continue from ed17af2e92a0d0fbd350bcdfbb355c75126d568a. Add an inactive, per-namespace hash-chained projection transcript and a thin joined replay composition. A complete transcript of the supplied event set is not proof that the set is complete in the real database. Use one fixed membership revision, one namespace event and at most one paired object event per logical commit, plus separate object-only begin-fence after namespace barrier. Do not model confirmation, cleanup spend, terminal execution, real attempt receipts, handoff observations, membership changes or cross-namespace global ordering yet. No live adapter or authority.

## Specific cause and before / after
Phase 17 binds one paired append to a later closure but cannot represent shared chronology for all operations. Independent journal sequence numbers can admit internally consistent histories with missing or differently ordered shared commits. Namespace-only account/bucket issuance and part-token issuance observations cannot be fabricated as object events.

| Concern | Before | Review contract |
|---|---|---|
| Membership | Supplied lists | Genesis binds sorted member identity digests including empty journals |
| Commit identity | Independent references | Unique commit UUID and contiguous ordinal |
| Event coverage | Individual journal replay | Exact projections consumed once, in order |
| Namespace-wide issuance | Separate namespace journal | Explicit namespace-only commits |
| Object fence | Final barrier consistency | Object-only fence must follow namespace barrier |
| History truncation | Undetected if both sides omitted | Exact supplied checkpoint count and head digest |
| Trust | Unverified | Still reference-only; no authenticity claim |

## Architecture
```mermaid
flowchart LR
 M[Namespace + fixed membership revision] --> G[Genesis digest]
 G --> C[Ordered logical commit chain]
 N[Namespace events] --> C
 O[Object event projections] --> C
 C --> K[Exact supplied checkpoint]
 N --> J[Joined state replay]
 O --> J
 K --> R[Reference consistency]
 J --> R
 R --> D[Execution disabled]
```

## General and specific logic
- Bounded decoded-data snapshot: 131072 values, aggregate string characters 8 Mi, depth 12, individual string 8192, dense arrays at most 8192, plain/null-prototype records at most 64 identifier-shaped keys. Reject accessors, symbol/nonenumerable fields, sparse arrays, nonfinite or nonintegral numbers, unsafe keys. Not an adversarial proxy sandbox. Cap 128 members, 4096 namespace and individual object events, 8192 total projected events and 8192 commits. Review caps are not retention policy.
- Domain-separated SHA-256 genesis binds namespace, positive fixed revision and sorted object/member identity digests. Commit digest binds exact decoded namespace/object event data, object ID, unique commit UUID, contiguous ordinal and previous digest. Checkpoint count/head supplied independently in future authoritative read; no signature, receipt, actual global commit ID registry or database timestamp. No automatic checkpoint generation from untrusted history for operational use.
- Consume each supplied namespace and object projection once, exact data and sequence in order. Namespace-only register/retire root, barrier, account authorization and bucket token lifecycle; part-token issued observation remains namespace-only while its admit/dispatch/uncertain/close/never-dispatched are paired. Ordinary writer lifecycle paired with exact target, operation and request digest; close maps to conclude. Namespace epoch changes at barrier; reject later admit/dispatch/register. Object-only begin-fence after namespace barrier, unique root/node/barrier/fence IDs within this supplied transcript. Commit IDs have their own uniqueness set. No cross-namespace uniqueness assertion. Reuse Phase 10 joined model for full lifecycle and class-specific proof checks; core alone explicitly projection-consistent-only and is not a state machine. The composition takes a snapshot and derives object projection identity digests from actual supplied joined identities. It does not authenticate identity or check every receipt/handoff.
- A missing member or projection, duplicate or reordered commit, altered event, stale revision/checkpoint or fabricated pairing fails relative to a fixed checkpoint and supplied histories. A consistently rebuilt truncated transcript plus replacement checkpoint is not detectable without trusted current state. Actual atomicity, membership completeness, namespace overlap, global accounting, provider evidence, chronology of transport/closure observations and proof of freshness remain unresolved. Root rotation is represented as separate namespace lifecycle entries; atomic multi-event rotation grouping is not proven. No actual operational permissions, retries, closure writes or cleanup exception.
- Source review and tests: core is independently executable and intentionally excludes real state-machine logic; two joined composition cases prepared separately.

## Step-by-step implementation
1. Implement and test the bounded projection core; compose with existing joined replay without modifying its prior contracts.
2. Run new composition plus all outstanding Phase 10/17 and PostgreSQL fixtures in supported environments. Fix runtime defects before further persistence work. Extend transcript to real committed attempts, rejected/unknown submissions, handoffs, observations, multi-event atomic rotation and paired closure, authoritative membership revision changes.
3. Design authenticated authoritative checkpoint and completeness/retention rules; bind actual identity, namespace equivalence, credential ancestry, provider request and independently verified evidence. No inference of drainage from hashes.
4. Review exact cleanup-spend lane and independent attestation only after durable proof, all writer coverage and provider exclusivity are demonstrated. Keep release NO-GO.

## UI / manual / release
Existing UI and manual unchanged. No live migration, credentials, provider operation, route, deployment or capability change.

## Executed verification
Core isolated Node 22.16.0: 8/8 tests passed. Strict standalone TypeScript 5.8.3 no-emit check on core and core tests passed. Exact tested local Git blobs d5efb2959e996767869a97a707617ced366e65a8 and 40d0622ccfcf0301003558657b8bdc8411bdd363. Node remains below project minimum 22.18.0. Two joined composition regression cases prepared, not executed; joined dependency chain not fully materialized locally. No full project test/typecheck, SQL compilation, actual concurrency, persistence or provider calls. Local UID 0 and psql not on PATH. All eleven backend capability guards remain false. Release NO-GO.
