# D3 release readiness — phase 21: unified transaction inventory

## Goals and decisions
Continue from a36de2e6fe9ab60f1b7b1169ae8a59e49d70dec1. Add inactive cross-lane identity review and a combined checkpoint. Compose both lane reviews from one immutable supplied snapshot; preserve earlier synthetic same-attempt/commit/receipt UUID convention. No actual global database registry, authorization, transport or live route.

## Cause, before and after
Phase 19 and 20 independently bind paired and namespace issuance transactions. Separate lane ID sets permit cross-lane collisions; separate checkpoints do not pin one combined inventory. Paired handoff cutoff lacked ancestor terminal events.

| Concern | Before | Review change |
|---|---|---|
| Attempt, receipt, handoff | Separate sets | Shared reference registry |
| Late/conflicting receipts | Final summaries | Register all valid bound positive references |
| Provider outcomes | Independent handoffs | Cross-lane unique outcome IDs |
| Missing unresolved attempts | Lane checkpoints | Combined lane-tagged inventory digest |
| Ancestor closure | Root and own cutoff | All ancestor terminal cutoffs |
| Prior parent uncertainty | Potential overrestriction | Not a permanent descendant stop |
| Verification | Separate snapshots | Same supplied snapshot and aggregate counts |

## Architecture
```mermaid
flowchart LR
 S[One supplied joined snapshot] --> I[Combined inventory checkpoint]
 I --> R[Shared reference identity registry]
 R --> P[Paired binding review]
 R --> N[Namespace issuance review]
 P --> C[Compare chronology head and counts]
 N --> C
 C --> D[Reference consistency only / execution disabled]
```

## General and specific logic
- Reuse bounded decoded-data snapshot, cap 512 commits and 256 attempts per lane, 128 observations and handoff events per attempt. Prepare domain-specific proposal and replay admission and handoff. Register all supplied commit IDs and reserve attempt IDs before receipt/handoff processing. A committed attempt must alias its own exact commit, namespace transition, request, sequence and epoch and lane shape. Unknown and rejected attempts cannot collide with commits or have a handoff. Exact namespace and revision required. Include all valid bound positive receipt references even late or contradictory; malformed or unrelated references remain unknown. Receipt may alias its own attempt (including rejected-final with no commit); a commit aliases only its consistent committed attempt/receipt. Repeated same-kind receipt/provider ID in one attempt counts once; prohibit cross-attempt and cross-category reuse. Handoff IDs unique. Object, root/node, actor/session and incarnation ID domains remain separate. Actual cross-namespace allocation and persistence unverified.
- Combined domain-separated SHA-256 digest includes chronology head, sorted complete lane-tagged attempt rows including unknown, rejection, conflicts, observations and handoff positions; counts per lane checked. Missing rows detectable relative to independently maintained checkpoint only. Core does not validate full projection chain, actual historical proposal heads, complete required attempt coverage or chronological handoff positions. Full lane reviews are mandatory. Isolated inventory tests intentionally use partial synthetic projections.
- Composition snapshots all inputs together, checks combined inventory, derives subordinate checkpoints from same snapshot, then runs paired and namespace reviews. Require same chronology head, paired reported namespace dispatch count equals namespace reviewed dispatch count, and combined committed/rejected/unknown/conflicted counts equal lane totals. No retry, settlement, signature, provider permission or authority.
- Paired normalized core records parent chain and terminal ordinal, rejects duplicate dispatch across both lanes. New claim/send marker must precede all ancestor terminal events, original root retirement, barrier and own uncertainty/closure. Earlier ancestor uncertainty is not a permanent stop after legitimate issuance; full lineage replay checks issuance. Late outcomes allowed. Defensive normalized test uses partial projection where full lineage would already reject premature closure.
- No app imports, live migration, credentials, routes or deployment. Existing UI design and manual unchanged. Actual multi-event rotation, authoritative membership, all-domain/global identity registry, authenticated monotonic checkpoints, durable submission/handoff chronology, retention, exact cleanup spend and independent proof remain unresolved.

## Implementation sequence
1. Verify exact tested files and run full joined suite on supported Node plus pending PostgreSQL 16 rehearsals.
2. Design independently authenticated checkpoint lifecycle, global identity allocation, atomic rotation and shared submission/terminal/handoff chronology; prepare durable transaction, concurrency and recovery tests.
3. Review unified closure, exact cleanup-spend, provider exclusivity, evidence and all deployed writer paths before independent issuer.
4. Require end-to-end validation and explicit approval before live activation.

## Executed verification
Node v22.16.0: 52 isolated tests passed, 0 failed (42 previous tests rerun, eight new cross-lane cases and two added paired ancestry/dispatch cases). Strict TypeScript 5.8.3 no-emit passed on isolated modules and tests. Local tested changed blobs: inventory 85acb990a6d8aef147fa68a58eb03fca0f5ccd9c, tests 047efb1c164a46261c2ae538d0a1b37147a7e1d4, binding core fe8214564b85a9587cf313258c6d544428ef59cb, core tests 68ffe4618cf839440b34eacd52399df2eebbdd5f. Nine unchanged dependency/test hashes verified against parent. Two full joined composition tests prepared, not executed or typechecked because joined dependency chain unavailable. Node below project minimum 22.18.0; UID 0, psql not available. No SQL execution, concurrency/restart, supported full build or real provider request.

## UI/manual/release
All eleven backend capability flags remain false. No frontend or manual change. Release NO-GO.

Final candidate source verification: all four changed core/test blobs matched exact local source after reconciling one whitespace-only test formatting difference. Reran all 52 tests and strict isolated TypeScript verification against those exact sources: passed. Both prepared joined composition cases remain unexecuted. Candidate commit 92bd4befaa48b0f354634ce36c3a055dc79b443f; all eleven capability guards verified false.
