# D3 release readiness — phase 4: canonical identity and transaction review contract

## Goals and decisions
Continue from fca69674d734f7bb463d1650e1f644d9092cc1a8. Prepare a pure canonical resolver and compare-and-append planning contract over the phase 2 journal model, without a DB execution port or a provider/authority entrypoint. PostgreSQL remains unavailable; the phase 3 rollback-only rehearsal is unchanged and unexecuted. No new tables, grants, signing authority or operational capability. No UI or manual changes.

## Cause / before and after
Earlier replay checked logical scope and ordered transitions, but did not resolve registry/tenant/binding identity or compare the caller's reviewed head to a fresh journal. New review functions validate exact registry object/reservation/slot and destination organization/group, recompute existing binding fingerprint, derive a credential-independent physical key digest, compare both object and physical-key claims, and prepare a single append with a current epoch and contiguous sequence. The physical digest hashes the exact account, bucket and provider object path using a domain-separated JSON tuple, independent of mode, role, tenant and key ID. The actual path includes destination UUID and object UUID, as existing B2 single and multipart adapters do. It is NOT proof of provider alias exclusion. No raw provider coordinates leave the resolver. Any disagreement or only one existing scope lookup denies. A null lookup must mean proven absent, not inaccessible. The pure functions cannot authenticate inputs or verify evidence.

## Architecture
```mermaid
flowchart LR
 R[Locked canonical registry and destination] --> I[Identity resolution]
 B[Trusted binding coordinates] --> I
 I --> C[Object and physical digest lookup]
 C --> H[Complete immutable journal and expected head]
 H --> M[Existing pure transition model]
 M --> P[Proposed compare-and-append event]
 P -. future atomic transaction .-> J[Private journal and quota]
```

## Specific transaction contract
- The future caller must load authoritative rows, not browser projections. Validate organization, exact reservation kind and binding; match registered destination, group and original reservation, require physical_binding_matches. Do not infer that fingerprint or alias digest proves exclusive writer coverage. D2 role must correspond to applicant/output kind; D3 role to workflow; maintenance requires separate authority. D3 fence transitions apply only to workflow reservations.
- Acquire the existing global storage budget lock first for shared-ledger mutation. Source confirms storage_lock_budget_v2 locks its singleton row FOR UPDATE; existing recovery paths then lock job/attempt/reservation and actor/org/group rows. Do not introduce an inverted order. Under reviewed ordering lock exact existing domain rows and destination/registry binding, then serialize per-global-object scope acquisition (including missing scope: lock canonical registry row, not a nonexistent row), load both uniqueness claims, fence/operation rows and full journal, compare exact expected head. Conflict or absent proof denies; do not automatically retry. Actual deadlock freedom is unproven.
- Replay whole journal under lock; compare scope, physical digest, epoch, sequence and domain-separated journal digest (sorted event keys). Derive event sequence/epoch internally, reject stale or divergent history, duplicate admission or dispatch and unauthorized role/class combinations. Digest is a consistency marker, not an authentication or completeness proof. At most 4096 events in review model; no compaction or omitted history. Global operation uniqueness is a future DB constraint, not proved by per-object review.
- Validate current actor/session, exact domain authorization, approved job, operation/spend/closure/coverage evidence and all token/writer exclusivity independently inside the eventual transaction. Append operation/fence identity and event in one transaction with existing org quota accounting; confirm durable commit before any provider request. No provider I/O inside the database transaction. Ambiguous commit or mutation keeps work held; do not replay side effects. Transaction rollback must undo all related rows and meter changes. Never use a pure plan as permission to dispatch or attest.
- Proposed next implementation: reconcile SQL schema/catalog in isolated PostgreSQL 16; implement a closed transactional append rehearsal with independently validated references, global identity and lock order; test real parallel admission/fence, sequence race, absent-scope race, rollback, cross-tenant/physical alias, restart and journal cap. Only then review integration across all D2/D3/maintenance writer and token paths and evidence/issuer contracts.

## Verification
Six new offline regression cases prepared for exact identity, mismatch, paired lookup, stale/divergent head, simulated fence ordering and writer family. Full checkout and PostgreSQL still unavailable. Actual execution results are recorded separately; no full build, live SQL, external provider, CI or deployment. Pure source is unmounted and cannot attest drainage, authorize a mutation or release storage. Release NO-GO.

## Executed isolated verification and head binding correction
Reused the locally hash-verified phase 2 model and tests; copied the exact committed binding helpers and new source/test. Added group ID, reservation kind, reservation ID and slot ID to the journal digest, so a head from a different reservation projection cannot be substituted even if object and physical digest match. Added negative assertions for this substitution. Ran both fencing suites using Node 22.16.0 `node --experimental-strip-types --test tests/workflow-writer-fencing-*.test.ts`: 15 passed, 0 failed (9 prior model cases and 6 new transaction cases). Final local module blob 2ab902b4d3973b261e77d2f486a55545f76b990c and test blob e383148a56b51745fef595a295bfd65976a595b2; dependencies match prior repository blobs. All 11 backend candidate flags remain false. This was a local runtime test, not a complete TypeScript check, supported-engine test, database transaction, parallel locking test, provider identity verification or actual writer fencing. PostgreSQL binaries and complete dependency checkout remain unavailable. No activation.
