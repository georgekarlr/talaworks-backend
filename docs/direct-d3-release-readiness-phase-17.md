# D3 release readiness — phase 17: unified writer admission and closure review

## Goals and decisions
Continue from ecca40c7002418af3152f5ef112e27f95c27ff91. Compose Phase 10 joined journal planning, Phase 13 admission outcome review, Phase 15 handoff review and Phase 6 closure evidence for one exact historical paired append. Do not add a database adapter, authority, transport, signer, retry, RPC or live integration. Preserve previous modules and fixtures. Choose conservative conclusion linkage: require an exact structurally observed provider outcome digest in the closure, not only a successful transaction reference or pre-send exclusion. A complete multi-operation commit transcript and namespace-only issuance binding are separate work.

## Specific cause / before and after
The components could each accept structurally valid but unrelated proposals, dispatch receipts or closure references. A caller could supply a Phase 13 request independently of the actual Phase 10 planned events. A Phase 6/10 closure might match both ledgers without matching the transport outcome reference. Bind these at one inactive boundary.

| Concern | Before | Unified review |
|---|---|---|
| Admission proposal | Caller supplied 16 fields | Derived from validated paired append plus context |
| Commit reference | Independent request | Exact derived proposal digest |
| Handoff | Separate dispatch reference | Composed only for committed dispatch |
| Historical scope | Separate snapshots | Same supplied membership/identities and exact prefix |
| Closure | Paired evidence fields | Exact dispatch sequence and handoff outcome linkage |
| Unsafe inputs | Older parser assumptions | Bounded own-data snapshot before replay |

## Architecture
```mermaid
flowchart LR
 J[Historical joined journal] --> P[Exact paired append]
 C[Attempt / actor / session / revision references] --> P
 P --> A[Derived Phase 13 proposal]
 A --> R[Admission outcome review]
 R --> H[Phase 15 handoff review]
 J --> L[Later joined history prefix check]
 P --> L
 H --> E[Exact provider outcome reference match]
 L --> E
 E --> D[References consistent only / execution disabled]
```

## General / specific logic
- Copy decoded plain records, dense arrays and bounded primitive data before existing review calls. Limit 65,536 visited values per snapshot, depth 12, strings 8192, arrays 16,384, record keys 64 and identifier-shaped keys without commas. Reject accessors, symbols, nonenumerable fields, sparse arrays, nonplain prototypes and undefined/nonfinite values; this mitigates older key-join ambiguity and accessor risk at this new boundary, not a sandbox against adversarial proxies or a global parser rewrite. Require exact identity shape plus group/reservation/slot UUIDs and allowed reservation kind; prior canonical scope/digest checks still apply. Real identity/namespace provenance is external.
- Reuse planJoinedWriterAppend to derive exact namespace and object events and both expected/next joined digests. Derive Phase 13 operation, request, namespace/object, canonical identity digest, transition and next sequences/epochs; accept only exact attempt/actor/session/membership-revision context and run existing proposal validator. Return immutable review references, no permission. No caller-overridable request fields. Actual membership revision and actor/session remain supplied references, not authenticated or bound to a database registry.
- Review admission history against the derived proposal; handoff is optional, and only allowed with a consistent committed dispatch reference. Existing Phase 15 rejects fresh claims from recovered-held history; unknown, rejected and non-dispatch outcomes cannot create a handoff. Missing handoff is not evidence of no send. No automatic resubmit or transport callback.
- For one historical dispatch conclusion, replay both prior and later joined histories; require identical namespace/member identities, unchanged prior namespace and every object journal prefix, exact proposed dispatch at next sequences on both sides, and preservation of prior closure records. Require Phase 15 outcome-reference and exact Phase 6/10 conclusion closure for the operation/identity/request/dispatch sequence; the common providerOutcomeDigest must equal the handoff outcome digest. The joined review already validates closure digest, common namespace proof fields and additional token references. Outcome is not actual drain or token unusability; all refs remain syntactic. Excluded-before-send after recorded dispatch is not Phase 2 never-dispatched and is deliberately held. Do not reinterpret outcome or closure references as a fence confirmation. No generic closure write contract or cleanup exception.
- This is one paired append/closure consistency review, not a complete commit transcript across multiple operations, namespace-only account/bucket issuance, all attempted submissions, or handoff timing relative to rotation/barrier/closure. Identical supplied prefixes cannot prove completeness, authentic chronology or global uniqueness. Member revision changes are deliberately not supported for this comparison. Existing read-only/maintenance/cleanup adapter authority remains unimplemented. Future real integration must use authenticated, locked registry/journal data, a durable shared commit identity and complete historical coverage. Neither a structural outcome nor a closure can justify dispatch or attestation.
- No application code imports this module; existing transport, signer, routes and capability guards remain unchanged.

## Step-by-step implementation
1. Compose the inactive contracts and prepare regression tests for exact derivation, stale/mismatched proposal, context substitution, unknown/rejected attempts, recovered handoff, prefix divergence, unsafe input and mismatched outcome/closure.
2. Execute pending Phase 10/17 and full supported Node/project suites and isolated PostgreSQL 16 fixtures; resolve actual SQL and runtime defects before live integration. Unify all operations with a complete shared commit chronology and authoritative membership revision, including namespace-only issuance, root rotation, multipart session and closure.
3. Design atomic paired closure, shared meter/retention, verified real provider outcome, positive owner exclusion, token inventory/unusability and independently authenticated drainage; no inference from timeout, missing rows or local cancellation.
4. Independently review all writer paths and exact cleanup-spend lane, authoritative evidence and provider exclusivity before issuer and live integration. Keep release NO-GO until end-to-end verification and explicit approval.

## UI / manual / release
Existing UI and user manual unchanged. No provider requests, credentials, migration, live database writes, routes or deployment. Release NO-GO.

Additional prepared regressions exercise part-token issuance with exact session history and additional token references, and matching a reconciliation outcome after an ambiguous response. Prior closure preservation uses an operation-ID map rather than repeated full-list searches.

## Executed verification and remaining blockers
Re-fetched the committed Phase 17 sources at d4ba154d4ad534ec4ea548a1a2d92f28648a981f (module blob b289c366950b6003cbe93e4ca2375dc9e786ba16, test blob 578fda2f028f68aeaa19db49be2858d282ffdad5). Seven source assertions passed on these exact texts: plan derivation, admission linkage, handoff restriction, prefix/closure preservation, outcome reference linkage including multipart coverage, bounded own-data snapshot, and disabled execution boundary. Ten new Node regression cases prepared, not executed. Actual isolated Phase 13 and Phase 15 regression suites rerun locally on Node 22.16.0: 16 passed, 0 failed; strict standalone TypeScript 5.8.3 no-emit check on the two earlier modules and tests passed. All four local Git blob hashes match re-fetched committed files (module/test pairs 15513bb94c1efb00308809a7df103d11ad07e757/cdd44da5debbe26acc069ad9143913199816b2d3 and 9ec459a1c556f0071627163c9fb569cebb8121bb/ff78af4b70e92797ab8627e2b897cf18db8a42c1). No supported full project build or Phase 10/17 runtime/typecheck: full joined dependencies not available locally, raw repository download failed DNS. Node remains below project minimum 22.18.0. Local UID 0, PostgreSQL tooling unavailable on PATH; no SQL compilation/execution or race/restart validation. No real authenticated evidence, complete historical commit transcript or runtime integration. All eleven backend capability flags remain false. No deployment.
