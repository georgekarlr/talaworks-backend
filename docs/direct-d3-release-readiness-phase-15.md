# D3 release readiness — phase 15: single-use dispatch handoff review

## Goals and decisions
Continue from e83bc1afddc8aa933679a0df6bd49fa881033641. Compose Phase 13 admission outcome review with an inert transport ownership and send-history contract. No live transport, authority, retry API, dispatch permission, credentials, or database writes. Preserve Phase 14 synthetic fixture. Choose conservative unknown handling rather than pretending exactly-once provider delivery is possible across a database/network crash gap.

## Cause / before and after
A committed dispatch journal event does not prove a request was sent, and recovering the commit cannot justify sending again. A worker can crash after a claim, after a send marker, or after a provider side effect but before recording the result. An unobserved response is not proof of no effect.

| Concern | Before | Review contract |
|---|---|---|
| Dispatch commit | Structural outcome | Exact dispatch proposal and commit receipt references |
| Transport identity | Unbound | Handoff ID, worker incarnation and transport digest |
| Recovered commit | Ambiguous | Recovered-held; no fresh claim in replay |
| Ownership | Unspecified | One claim within one history, no transfer |
| Send marker | Unspecified | One possible-send boundary; claim alone remains outstanding |
| Unknown response | Ambiguous | Dedicated reconciliation; late reply cannot resolve ambiguity |
| Pre-send exclusion | Unspecified | Positive owner revocation and send exclusion references |
| Provider acknowledgement | Unverified | Outcome-reference only, never token closure or drainage |

## Architecture
```mermaid
flowchart LR
 P[Phase 13 dispatch outcome review] --> H[Bound handoff reference]
 H --> I[Initial response history]
 H --> U[Recovered-held]
 I --> C[One historical claim]
 C --> S[Possible-send marker]
 C --> X[Positive pre-send exclusion refs]
 S --> O[Unknown or observed provider outcome]
 O --> R[Dedicated reconciliation]
 R --> D[Execution disabled]
 X --> D
 U --> D
```

## General and specific logic
- Require Phase 13 exact dispatch proposal and consistent committed-reference. Bind its proposal digest, commit record ID and evidence digest to supplied handoff UUID, owner incarnation UUID and transport digest using domain-separated SHA-256 ordered tuple. No raw HTTP envelope, token, key, URL or body. Actual canonical transport digest, role, namespace, exact request and authenticated custody remain external. Admission and uncertainty commits are not dispatch commits. Reject malformed or conflicting admission history. Only the first exact response after submission may classify the history as initial-reference; reconciliation-first or timeout followed by lookup is recovered-held. This is history classification, not evidence of a live owner or freshness across restart.
- Replay one bounded contiguous history (128 events). Exact enumerable own data fields, reject extra keys, accessors and symbol fields. One historical claim, one owner reference, one send-boundary marker, no ownership transfer, lease-based reopen or retry. Claim alone remains claimed-unknown even before send marker, because absence of a marker does not prove no send. Pre-send exclusion requires explicit owner revocation and send exclusion references, only before a recorded send boundary; exclusion cannot reopen the history. This conservative model refuses exclusion after send marker even if later evidence might prove no effect. Malformed history throws; future integration must hold rather than dispatch.
- Missing, malformed or wrong-bound response/lookup does not establish outcome. Once ambiguity is observed, late response cannot resolve it; dedicated reconciliation may return a structurally consistent reference. Contradictory positive outcome references stay conflict-held for the rest of the history, including late responses. A matching response or exclusion is not provider truth, token inventory/unusability, independent drainage or authority. No output grants execution, send, retry, settlement or release.
- A single supplied replay cannot guarantee global single-use: two independently supplied histories can each describe a claim. Future durable uniqueness must bind one handoff to the global dispatch attempt/operation, one authenticated live incarnation and canonical transport request, under the authoritative lock/commit protocol. Initial response histories can be replayed after restart; never treat initialReference as permission, freshness, a compare-and-set or new transport ownership. Persist claim and possible-send marker before I/O; do not allow a stale owner or reassignment to send; coordinate barrier and credential rotation with in-flight owners. Actual send exclusion must be independent positive evidence, not missing marker, timeout or local cancellation. No automatic retry after uncertain commit or uncertain send. A future implementation needs explicitly reviewed one-shot transport, disabled implicit retries/redirects and durable reconciliation; provider guarantees remain unverified.

## Step-by-step next implementation
1. Add composable review and regression coverage; keep all live routing unchanged.
2. Design synthetic persistent handoff uniqueness and immutable claim/marker/outcome records bound to Phase 14 committed dispatch, not admission. Exercise concurrent claims, claim versus exclusion, marker versus barrier/rotation, unknown commit/unknown send, crash/restart and conflicting observations. No provider I/O; no lease takeover or replay.
3. Run pending isolated PostgreSQL and supported Node/project suites; reconcile actual membership, accounting, session lineage, provider request digest, authority provenance and locking. Confirm provider/runtime guarantees and exact cleanup-spend lane separately.
4. Only after independent durable proof and operational review design a live one-shot handoff boundary covering every writer. No fallback, live writer mount, signer or capability activation yet.

## Executed verification
Node 22.16.0 isolated tests: 16/16 passed (eight Phase 15 and eight Phase 13 rerun), after correcting the reconciliation-first classification and adding that regression. Strict standalone TypeScript 5.8.3 no-emit check passed for both modules and tests using installed Node type declarations. Local tested blobs 9ec459a1c556f0071627163c9fb569cebb8121bb (module) and ff78af4b70e92797ab8627e2b897cf18db8a42c1 (tests); Phase 13 dependency and tests match previously committed blobs. Node below project minimum 22.18.0. Other prior suites not rerun, pending Phase 10 runtime and PostgreSQL execution remain blocked; no full project build. No provider or DB calls. All 11 backend flags remain false.

## UI / manual / release
Existing UI design and user manual unchanged. No filename surfaced in app, no production credentials, migration, provider requests, configuration or deployment changed. Release NO-GO.
