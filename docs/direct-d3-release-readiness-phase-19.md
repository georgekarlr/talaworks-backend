# D3 release readiness — phase 19: unified transaction binding review

## Goals and decisions
Continue from d19479427a244c8a86e7fe7ada1ad8e14ebd3e47. Add an inactive normalized binding core and joined composition to associate every supplied paired admit/dispatch/uncertain commit with an exact attempt and receipt, retain rejected/unresolved submissions, and link dispatch handoffs and outcome references to supplied chronology. Adopt Phase 14's synthetic convention: attempt ID and committed receipt record ID equal the paired commit UUID. This is not an operational global ID protocol. Namespace-only account/bucket dispatch is counted as not yet covered by the attempt/handoff contract. No live adapter, provider calls, permission or retry.

## Cause / before and after
Phase 18 checks projection order and checkpoint but has no binding to submissions or possible sends. Phase 17 reviews one historical proposal. A receipt or transport history that is independently valid can refer to a different transaction; an unresolved attempt may also be omitted unless the evidence inventory is pinned independently.

| Concern | Before | Prepared review |
|---|---|---|
| Paired commit | Shared projection ID | One exact committed attempt and receipt |
| Rejection / ambiguity | Independent review | Retained unmatched submission; no commit collision |
| Proposal heads | Individual prefix | Derive from each committed historical joined prefix |
| Handoff | Separate history | One handoff ID and supplied chronological positions |
| Barrier / retirement | Separate lifecycle | Claim/marker before barrier, original root retirement or uncertainty/closure |
| Issuance and closure | Journal evidence refs | Matching prior provider outcome reference |
| Omitted submissions | Not bound by journal chain | Independent attempt inventory digest |

## Architecture
```mermaid
flowchart LR
 J[Phase 18 joined commit transcript] --> P[Reconstruct historical prefixes]
 P --> A[Phase 17 exact derived proposal]
 A --> C[Phase 13 admission outcome]
 C --> B[Normalized commit/attempt binding]
 C --> H[Phase 15 handoff replay]
 H --> B
 I[Supplied attempt inventory checkpoint] --> B
 B --> R[Reference consistency only / execution disabled]
```

## General and specific logic
- Core is independently executable on normalized projections and already-reviewed attempt/handoff references, not a raw-input API or replacement for Phase 8/10/13/15/18 replay. Validate unique commit/attempt/receipt/handoff IDs within one supplied namespace, exact fixed membership revision, object identity, operation/request and both event sequences/epochs. Require every paired admit/dispatch/uncertain commit to have one committed reference under the synthetic shared ID convention. Unknown/conflicting attempts cannot collide with any commit ID or have a handoff; rejected references cannot collide with a committed record. No inferred rejection, repeat submission or dispatch. Missing handoff or unresolved/excluded/conflicting handoff is held if no issuance/conclusion; cannot satisfy issuance/conclusion.
- Chronological positions are supplied integers meaning after logical commit k and before k+1. Nondecreasing, at or after exact dispatch commit. Claim and possible-send positions must precede original root retirement, namespace barrier and operation uncertainty/close. Late observations can be retained after retirement/barrier; matching observed outcome must precede paired conclusion or part-token issued observation, not simply match a later digest. Conservative same outcome reference for issuance and conclusion, not proof of real provider result. Position records do not prove real temporal order, positive owner exclusion or atomic relation to provider effects.
- Composition snapshots decoded data using Phase 18 bounded snapshot, validates full joined chronology and Phase 13/15 histories. An independent supplied binding checkpoint pins chronology head plus sorted complete supplied attempt rows (including observation histories, handoff positions and request context), attempt count and digest. All raw attempt rows are referenced; omission detected only against a trusted independently maintained checkpoint. A replaced checkpoint with rewritten history is not detectable. No authenticity, current-state or retention guarantee. No raw secrets intended in inputs.
- Composition reconstructs prefixes incrementally, including prior closure records, and invokes Phase 17 for each paired admit/dispatch/uncertain to derive the exact historical proposal from real supplied projection fields. Compare proposal digest, not only counters. Derive earliest accepted outcome by replaying handoff prefixes, not by accepting a caller outcome timestamp. Core permits 8192 commits and 512 normalized attempts; more expensive composition limited to 512 commits and 256 attempts, further constrained by Phase 18 snapshot limits. These are review limits, not storage retention. Uncommitted requests are structurally reviewed but their historical proposal heads are not derived from an actual commit.
- No namespace-only attempt/handoff binding for account authorization/bucket-token dispatch (reported count); no complete rejected/unknown submission chronology, globally allocated IDs, multi-event atomic rotation, membership changes, actual provider-time/transaction ordering, independent evidence, exact cleanup spend or authoritative checkpoint. Core requires composition for full shape/state checks; normalized-only tests deliberately use partial synthetic projection references. Neither core nor composition grants operational permission, proof of drainage, token revocation, settlement or attestation. No app imports or route changes.

## Step-by-step implementation
1. Test the normalized binding core and prepare composition integration cases. Run full Phase 10/17/18/19 dependency tests and supported project build; fix runtime defects before expanding the persistence protocol.
2. Implement an independent namespace-only issuance attempt/handoff contract, actual shared submission/terminal/claim/observation chronology, global ID registry and atomic root rotation groups. Bind authoritative revision changes and exact cleanup separately.
3. Design independently maintained authenticated checkpoints with monotonic revision/freshness, durable retention and completeness, authenticated actor/session and provider evidence. Execute all pending PostgreSQL rehearsals, including actual rollback/race/restart checks and unified closure.
4. Only after all writer paths, provider guarantees and independent verification are demonstrated, review operational admission and attestation. Release NO-GO.

## Executed verification
Actual isolated normalized core Node v22.16.0: eight tests passed, zero failed. Strict standalone TypeScript 5.8.3 no-emit check on core and tests passed, using installed Node type declarations. Exact tested local Git blobs 38eae0739e3da85dc21f664e572507b4f306dc08 and ee5b3926b40183c6e27eb91c2947e58cd58dc5fd. Two joined composition cases prepared, not executed; composition not typechecked. Direct git ls-remote failed DNS; full joined dependency chain unavailable locally. Node below project minimum 22.18.0; UID 0 and psql not on PATH. No full suite, actual SQL/concurrency/restart, provider I/O or operational integration. All eleven flags remain false.

## UI / manual / release
Existing UI and manual unchanged. No migration, credential, provider, live database, route or deployment changes. Release NO-GO.
