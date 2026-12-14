# D3 release readiness — phase 28: canonical publication attempt and recovery references

## Goals and decisions
Continue from 7e66e06c3676261bccfa2d1145103308311140c2. Bind an already reviewed canonical signed checkpoint candidate to an immutable publication attempt, exact predecessor and snapshot generation. Reuse the existing shared admission outcome replay, keep recovery separate from publication readiness, and prepare a joined derivation. Do not add another unexecuted SQL persistence layer before the existing six rehearsals can run. No live issuer, signing service, publication port or authority.

## Cause and before / after
| Concern | Before | Review change |
|---|---|---|
| Record bytes | Canonical digest only | Exact UTF-8 digest preimage retained |
| Publication snapshot | Signed manifest reference | Generation and full-snapshot digest bound to attempt |
| Stale candidate | Expiry and predecessor review | Separate locked-boundary comparison contract |
| Missing acknowledgement | No publication-specific recovery | Unknown until matching committed reference |
| Late/conflicting receipt | Separate admission review | Shared sticky conflict and reconciliation semantics |
| Final rejection | Undefined durable contract | Remains unknown; no tombstone or retry grant |

## Architecture
```mermaid
flowchart LR
 J[Full joined historical candidate review] --> E[Publication attempt envelope]
 S[Decoded candidate snapshot + supplied generation] --> E
 E --> P[Canonical record bytes and proposal digest]
 C[Independent current predecessor and snapshot] --> B[Boundary comparison]
 P --> B
 P --> R[Exact historical recovery reference]
 O[Submission/response/lookup history] --> R
 B --> D[Execution disabled]
 R --> D
```

## General and specific logic
- The isolated normalized core accepts an exact previously reviewed Phase 26/27 result, signature hex, attempt UUID, generation and snapshot digest. Reconstruct the Phase 22 record digest preimage exactly as JSON.stringify(['checkpoint-record-v1', canonicalSigningMessage, signature]); retain those UTF-8 bytes as a string. Reject mismatched SHA-256, malformed signature encoding, inconsistent stream/issuer/predecessor/revision/registry/validity metadata and non-round-tripping JSON. Bound signing message length to 262144 characters. This core does not itself verify Ed25519 signatures or validate the manifest/lineage; the full joined historical review remains required. Coherently fabricated candidate data could pass the isolated structural core. Inputs are ordinary decoded data, not adversarial proxies.
- Domain-separated proposal digest pins attempt/stream/issuer, exact predecessor and next revision/digest, registry count/head, snapshot generation/digest and validity window. Separate current-state boundary comparison requires exact stream, predecessor, registry, generation and snapshot match and issuedAt <= now < expiresAt. Output snapshot-matches-only or held, always execution disabled. No locks are acquired; current state and trusted clock remain supplied references.
- Reuse Phase 13 shared admission replay. Exact committed reference must use the publication attempt UUID and deterministic evidence digest bound to this proposal and candidate record. Missing/invalid response or lookup remains unknown; delayed response after ambiguity cannot resolve it, matching reconciliation may, contradictory positive references stay conflicted. No publication rejection tombstone protocol exists; even rejected-final remains unknown. Recovery is historical and does not require current expiry or unchanged high-water. No authority, inference of absence, resubmission or retry. Evidence digest is not proof of durable commit; a future adapter must derive it only from an exact persisted row.
- Prepared joined composition invokes Phase 27 full joined historical review before constructing the envelope, derives domain-separated snapshot digest from stream, entire decoded registry and candidate joined inventory snapshots. Array ordering significant; this is conservative exact byte binding, not semantic canonicalization across different array ordering. Generation is separately supplied, not authenticated. This composition is unexecuted and not typechecked locally. It does not change existing signed message bytes. The Phase 24 synthetic SQL JSONB digest is not interchangeable with this digest.

## Durable persistence contract (design only)
1. Persist immutable submission with exact attempt UUID, proposal digest, canonical signed record bytes, predecessor, snapshot generation and digest before an independent publication transaction. Use globally unique attempt identity; no automatic retry. Retain unknown attempts across restarts and checkpoint inventories. Define a publication-specific authoritative allocation/retention contract before SQL.
2. Under documented budget/registry/stream locking and transaction isolation, compare actual current generation, complete snapshot digest, exact registry head/count, predecessor and trusted validity. Verify the exact canonical signed record against the independently pinned issuer, full manifest and historical review. No provider/network I/O inside transaction.
3. Store immutable canonical UTF-8 bytes and SHA-256 digest, exact attempt reference and all metadata; require bidirectional exact constraints to one committed publication result. Append revision and CAS high-water atomically; preserve prior records even as high-water advances. Use raw byte hashing, never reserialize PostgreSQL JSONB as the signing preimage.
4. Recover via exact attempt/proposal/record reference and verify stored bytes and publication association; current high-water alone cannot prove historical commit or absence. Unmatched lookup remains unknown. A future terminal rejection tombstone must exclude any subsequent commit under the same lock. Independent trusted head advancement, signer isolation, monotonic durable storage and crash recovery remain unresolved.
5. Execute existing six disposable PostgreSQL 16 rehearsals and full joined suites on supported Node before implementing/claiming the actual adapter. Cover competing candidates, stale generation, expired candidate, rollback, lost acknowledgement, later high-water, byte substitution and controlled restart. No new SQL execution or schema in this phase.

## Verification
Executed eight new isolated tests on Node v22.16.0: eight passed, zero failed. Strict standalone TypeScript 5.8.3 no-emit passed on the new module/test and exact shared admission replay dependency. New tested blob hashes: 782c45e88e2f263f5ec080e6362afc2484623543 (core) and d06041b6dbe8fcd7c2642b812b03e7239554b224 (tests); shared admission dependency 2ee05c4bac3b27f887d1ad13cc4a68ae951e3a91. Tests generate synthetic in-memory signatures for byte/digest binding; they do not verify signature authenticity in this new core. Prior Phase 27 reported 84 isolated tests passed; those were not rerun in this container (local workspace unavailable). Node below project minimum 22.18.0, UID 0, PG executables unavailable, direct git DNS failed. Joined composition, full suite, all database rehearsals and actual publication remain unverified. Manual CI unchanged.

## UI/manual/release
Existing UI and user manual unchanged. No live migrations, credentials, provider operations or deployments. All eleven capability flags remain false. Release NO-GO.
