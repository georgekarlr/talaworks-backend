# D3 release readiness — phase 33: canonical publication persistence rehearsal

## Verified baseline
Automatic CI run 49358772265 on 6875b5839eb2fcddba580964f19a4f50b9001af7 passed: 543/543 on each supported Node matrix entry, zero skipped or failed, all six PostgreSQL 16 rehearsals passed. All three jobs successful. This validates the existing synthetic fixtures and full joined tests; not actual provider exclusivity or live authority.

## Goal and decisions
Extend the existing checkpoint rehearsal after its verified revision-2 baseline, rather than replace it. Store immutable exact Phase 28 record and proposal bytes, bound metadata, separately persisted submission, and an exact checkpoint-to-attempt foreign key. Use synthetic stream/issuer, placeholder signatures, fixture clock and synthetic snapshot digest in place of the registry head. No signer or application adapter. Keep submissions outside the synthetic snapshot digest to avoid a self-referential candidate; complete authoritative publication inventory inclusion is future work.

## Before and after
| Concern | Before | New fixture |
|---|---|---|
| Publication submission | Caller arguments | Immutable separately inserted attempt |
| Record integrity | Synthetic digest | SHA-256 of exact bytea |
| Proposal integrity | No persisted bytes | Hash exact supplied Phase 28 proposal bytes and compare parsed metadata |
| Revision association | No attempt | Mandatory unique exact attempt FK for revisions >=3 |
| Snapshot and expiry | Synthetic CAS | CAS plus exact proposal and supplied clock window |
| Recovery | Revision lookup | Exact attempt/proposal/record lookup, historical evidence digest or unknown |
| Identity alias | Separate domains | Both insertion directions checked under budget lock |

## Architecture
```mermaid
flowchart LR
 S[Immutable submission bytes] --> P[Exact metadata + raw byte hashes]
 P --> L[Budget and high-water locks]
 C[Synthetic snapshot and clock] --> L
 L --> A[Atomic checkpoint insert and high-water CAS]
 A --> R[Historical exact reference lookup]
 R --> D[Execution disabled]
```

## Specific logic and implementation sequence
1. Extend only the private PG16 fixture with a guard requiring the baseline revision and no application schema. Store bytea record and proposal, generated raw SHA-256, expected predecessor, generation, allocation count, snapshot digest, issued/expiry. Parse JSONB only for metadata equality, never to recompute the raw digest. SQL validates the exact synthetic body shape and Phase 28 proposal fields but does not independently enforce canonical JSON encoding, verify Ed25519, authenticate clock or validate actual manifests. Generated digests are not evidence of authority.
2. Preserve old immutable checkpoints; new revisions require unique attempt FK binding exact record digest, predecessor, generation, count and snapshot. Existing monotonic head and deferred publication constraint remain. Separately submit, then publish under existing budget/head lock with exact proposal, predecessor, snapshot and expiry comparisons. No network, automatic resubmission or live operations. Lookup uses exact attempt/proposal/record and committed revision association; returns Phase 28-shaped evidence digest or unknown, even after high-water advances. Unknown is not rejection. No final tombstone protocol, actual authenticated trust or all-domain allocator. Privileged fixture owner can bypass normal function paths.
3. Add cases after existing runner's baseline assertions: tampered bytes, duplicate and cross-table UUIDs, wrong proposal, expiry, failure after insert, competing publications, allocation invalidating publication, explicit rollback, historical recovery and controlled restart. Test vectors use Phase 28 field ordering and synthetic signatures, built entirely in the fixture. No actual cross-language replay or signature verification in the new SQL. Test-only distinct attempts for intentional rollback cases; not operational retry advice.
4. Push to stage-1 automatic CI; inspect actual Node and all six PostgreSQL suite results. No new run is claimed before observing it. Next integrate verified canonical TypeScript bytes and evidence into disposable cross-language tests; full manifest derivation, independent current head, authenticated clock/signature provenance, production lock graph, accounting, publication attempt retention and real provider exclusivity remain open.

Existing application UI and manual unchanged. No live migrations, credentials, provider calls or deployment. All eleven guards remain false. Release NO-GO.
