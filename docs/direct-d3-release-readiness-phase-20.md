# D3 release readiness — phase 20: namespace-only credential issuance binding

## Goals and decisions
Continue from 8a4c3311db2e9e963497f109a26f41786f46c7c1. Add inactive account authorization and bucket upload-token attempt and transport reference review, with no fabricated object identity. Compose Phase 8 full namespace lineage and Phase 18 projection chronology. Extract shared reference-replay helpers from Phase 13 and Phase 15 while preserving their existing object-specific public wrappers and output semantics. These helpers expect domain-validated prepared references, never operational authority. Keep all application imports, transports, routes and capability gates unchanged. Phase 19 paired-writer binding remains separate; cross-lane global uniqueness is not yet verified.

## Cause / before and after
Account and bucket issuance events affect the credential namespace and cannot legitimately be represented by object-specific admission proposals. Phase 19 counted such dispatches but did not bind their transaction or transport references. Without a separate namespace lane, an old key's pending issuance or lost response can be omitted from a closure review.

| Concern | Before | Implemented review |
|---|---|---|
| Namespace issuance | Counted only | Distinct 15-field proposal domain, no object identity |
| Proposal | Independent event references | Exact before/after shared commit digest and ancestry |
| Missing response | Independent state | Shared unknown and conflict replay |
| Ownership | Paired writer only | Namespace dispatch handoff reference |
| Rotation and barrier | Separate replay | Supplied claim/send positions restricted by original root and barrier |
| Late issuance | State reference | Matching observed outcome must precede issued/close event |
| Descendants | Phase 8 model | Full lineage replay retains child-before-parent and token evidence checks |
| Inventory | Separate journals | Supplied independent attempt checkpoint |

## Architecture
```mermaid
flowchart LR
 J[Phase 18 projection chronology] --> P[Namespace-only proposal]
 L[Phase 8 lineage replay] --> P
 P --> A[Shared admission reference replay]
 A --> H[Shared handoff reference replay]
 H --> O[Preceding matching issuance / close references]
 I[Supplied namespace attempt inventory] --> O
 O --> D[Reference consistency only / execution disabled]
```

## General and specific logic
- Exact 15-field namespace issuance proposal: attempt, namespace, membership revision, record, parent and original key UUIDs, provider operation, request digest, transition, next namespace sequence/epoch, actor/session and prior/next shared commit digests. Domain-separated SHA-256; no object, physical key or session target field. Only account authorization and bucket upload-token issuance; part-token remains paired under Phase 19. Admit/dispatch epoch 1, uncertainty may be epoch 2. Actor/session/revision and actual request provenance are still supplied. A changed actor with rebuilt references cannot be detected without authenticated records.
- Reuse the Phase 18 bounded decoded-data snapshot and full projection validation plus exact Phase 8 namespace replay (role, ancestry, active root, issued parents, session/physical bindings, child-before-parent closure and token inventory/unusability). Review cap 512 commits and 256 namespace attempts; 128 observations and handoff positions per attempt. Same historical synthetic identity convention: committed attempt ID and committed receipt record ID equal the shared logical commit UUID. Require exact one-to-one namespace-only admit/dispatch/uncertain binding, actual previous/next commit digest and admitted parent/root/operation/request/sequence/epoch. No false object event. Unknown or rejected attempts do not collide with a commit ID, cannot carry handoff; no automatic rejection from absence. Rejected/unknown proposal heads do not have a real commit to derive from.
- Shared inactive reference replay functions preserve existing Phase 13 and 15 wrappers and behavior; new proposal domain is distinct. Original receipt and handoff digests remain structural, not authentic. Only consistent committed dispatch can carry handoff. One supplied handoff ID per namespace issuance inventory; claim and send boundary positions must precede barrier, retirement of original key, parent terminal event and own uncertainty/closure. Prior parent uncertainty does not itself stop a later child after parent issuance while its root remains active. Late observations allowed; earliest accepted matching outcome derived by prefix replay, not caller timestamp. Both issued and close events must follow that outcome and match its digest. Missing/ambiguous/excluded handoff may be held for open dispatch; cannot satisfy issuance or close. No send, retry, settlement or token usability grant.
- Independent supplied inventory checkpoint binds chronology head, count, sorted full namespace attempt rows including handoff positions and observations. Omitted rows detectable only relative to separately trusted checkpoint. Coherently rewritten histories/checkpoints cannot be authenticated by hash equality. Supplied ordinals are not actual network timestamps. Root retirement and replacement registration appear as separate events; actual multi-event atomic rotation still unverified.
- This module validates namespace issuance and full namespace lineage plus projection chronology, not Phase 10 object state replay or Phase 19 joined paired attempt/handoff binding. Cross-lane attempt/receipt/handoff uniqueness, authoritative namespace overlap, actual provider custody, true transport chronology, verified issuance/closure evidence, full retention/accounting and exact cleanup lane remain unresolved. No new schema, live routes, credential changes, provider requests or deployment. Reference-only results never establish quiescence, real revocation or permission.

## Step-by-step implementation
1. Refactor shared replay and test original contracts; compose namespace-only proposal, checkpoint, ancestry and transaction binding. Cover late issuance and prior parent uncertainty, retirement/barrier and descendant closure.
2. Combine namespace and paired writer inventories with one shared durable ID registry and full independently maintained checkpoint. Bind actual submission, terminal, handoff and observation transaction order, multi-event atomic key rotation and authoritative membership revisions; address Phase 19 ancestor-stop gaps and full joined replay.
3. Execute all pending Phase 10/17/18/19 joined tests, project build and disposable PostgreSQL 16 rehearsals. Validate lock graph, persistence, crash recovery, all writer coverage and independent evidence before designing live admission/attestation.
4. Keep exact cleanup-spend and operational activation separately reviewed. No execution grants until independent end-to-end verification and explicit approval.

## Executed verification
Node v22.16.0 isolated tests 42/42 passed: 10 new namespace cases plus eight each of Phase 13 admission, Phase 15 handoff, Phase 18 chronology and Phase 19 normalized binding rerun. Strict TypeScript 5.8.3 no-emit passed across the isolated modules and tests with installed Node declarations. Exact Phase 8 model blob 3c2250a2fe5e1832360f9f201eac41cacf10add2 also used. Local tested modified blobs: admission 2ee05c4bac3b27f887d1ad13cc4a68ae951e3a91; handoff 0a59d5bfd91807f6a1b872f12cdf12dcbe31d6d4; namespace review d03ea49db16125af4a0b644bd90c516295b406d0; namespace tests 9822134d1b20e620f9259eb886b122364d8ee028. Corrected a test that wrongly assumed actor provenance from rebuilt structural references and a parent-uncertainty cutoff that would deny valid later issuance ancestry. Node below project minimum 22.18.0. UID 0; PostgreSQL tools unavailable locally, SQL/race/restart and complete joined/runtime tests not executed. All eleven backend flags remain false.

## UI / manual / release
Existing UI and user manual unchanged. No file names surfaced in application; no production configuration or deployment. Release NO-GO.
