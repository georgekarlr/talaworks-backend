# 13D8B — hosted state provisioning and scope lifecycle

2026-12-09. Predecessor 13D8A 6940e8ea58631cba29eefbcbca9a8e955ae358c5. Source only. No CI, tests, builds, live verification or deployment.

## Goals, decisions and before/after

Before: static gate bound to one known scope. After: explicit offline genesis plan and owner-scoped provisioning from an actual active lease, followed by retirement of a sealed settled scope to a retained full archive. One active scope at a time. No replay, automatic recycling, initialization on a miss or infrastructure creation.

## General and specific logic

- Genesis derives nine exact records from existing admission, journal, ledger, job, owner, witness and anchor reducers, plus idle gate and scope registry. Returns bytes only. Independent operator provisioning and unused namespaces/rollback isolation remain mandatory; no existing state migration.
- Scope registry becomes sixth operational domain in a new domain-separated witness digest envelope. Retains complete canonical ledger and gate bytes plus scope digest, lease/fence and retirement time. No credentials, payloads or original filenames.
- Explicit provisioning requires exact active lease and journal, empty ledger, idle gate and unused registry. Mark scope active before initializing gate. Supply provision as broker ledgerFor and gateFor as transport gate resolver. Never resume after restart. One lifecycle instance per owned invocation.
- Retirement requires sealed ledger, matching closed gate, all calls acknowledged, absent matching lease and monotonic fence. Host must call only after independently verified settlement returned released. Archive before clearing working slots. No retirement of unknown or quarantined work; interrupted steps retain owner and require separately reviewed recovery. State checks alone are not proof of provider cessation.
- During private authorization prohibit all state writes; during fenced action permit dispatch gate changes only. Reject competing mutations before CAS, not after provider I/O. Actual exclusive hosting remains essential.
- Conservative archive bounds: max 32 entries, 32 KiB overall, 8 KiB pre-provisioning threshold. Actual capacity may be much lower. Retirement may fail if archive full. No evidence eviction; scalable partitioned retention remains pending.

## Architecture

```mermaid
flowchart TD
 G[Offline genesis] --> O[Exclusive anchored owner]
 O --> A[Exact active lease]
 A --> P[Explicit provisioning]
 P --> E[Fresh ledger and gate]
 E --> B[Existing broker and transport]
 B --> S[Independent certification and settlement]
 S --> R[Full sealed evidence archive]
 R --> I[Idle working slots]
 I --> P
 R --> W[Six-domain witness]
```

## Cause and solution

A gate digest depends on a lease generated at runtime, so static prebinding cannot serve new operations. Explicit scoped provisioning and full evidence retirement preserve the single-use contract. Absence of a lease is not terminal proof; independent settlement remains required.

## Implementation sequence

1. Add idle/genesis and scope registry (this increment).
2. Add explicit lease provisioning, gate resolution and sealed retirement (this increment).
3. Anchor scope registry and constrain coordinator mutations (this increment).
4. Compose with actual host, real rollback-protected backing, scalable retention and independent terminal evidence; implement safe recovery of interrupted transitions. No activation until enforceable.
5. Finish existing production-target composition, then deferred finished-product testing and bug fixes. Adapt existing UI; filenames hidden; update user manual only if user-visible behavior changes.

Source untested and inactive. No new infrastructure, credentials, migrations, provider operations or feature activation. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
