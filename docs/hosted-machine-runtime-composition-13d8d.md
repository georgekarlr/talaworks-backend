# 13D8D — hosted runtime composition

2026-12-10. Predecessor 13D8C 1e9ab2868e7aa64c812b8b0638583706ac6fa5ca. Source-only. No CI, tests, builds, live verification or deployment.

## Goals, decisions and before/after

Before: independent authority, scope, broker, transport and evidence candidates without a common invocation factory. After: private transfer and cleanup factories share a composable owner-scoped runtime. No serving registration, public capability advertising, new endpoint, deployment or implicit initialization.

## General and specific logic

- Validate pinned machine configuration and derive a sorted nonsecret destination manifest digest from actual reviewed configuration. Match the host's reviewed digest; copy key and destination config; keep transfer/cleanup machine bindings separate. Independent host must ensure actual credentials/keys, shared or globally coordinated exclusive ownership, restore isolation and trusted provider/identity transports.
- Common runtime composes prepared admission journal, authority, paired evidence verifiers, scope lifecycle and private fenced transport. Provision fresh ledger/gate only after active lease. Retire only after acknowledged independent settlement. Wrap authority transitions to track acquired lease, provisioning, uncertainty and settlement independently of returned HTTP status. A failed/uncertain operation leaves owner retained and instance blocked; no automatic retry. Conservative unused-release cases also block, requiring explicit recovery.
- Transfer factory calls existing storage edge and native bridge, checks exact route/method/actor continuity and uses trusted read-only identity callback plus mandatory canonical per-call authorization. Keeps existing response projection and CORS; private failure returns redacted unavailable. No legacy fallback. Existing edge-local instance ceilings are superseded by the conservative one owned invocation limit at this composition layer. No public routing or capability activation.
- Cleanup factory validates signed operator assertion before owner acquisition, creates owner-scoped job registry and authorization, and independently binds cleanup RPC/target via existing authorization adapter. Returns only existing redacted cleanup result after archive. No scheduler, job issuance or implicit replay.
- Host must supply actual private boundary verification, canonical authorization, independent evidence sources, pinned verifier, exclusive raw stores and explicit provider HTTP. This is not a production-ready service. No provider cessation or rollback independence inferred from dependency presence. Separate purpose factories must use the same truly exclusive owner or an independently enforceable cross-purpose barrier; no overlap permitted.
- Fixed archive capacity, one active operation, conservative poisoning and multiple anchored transitions may severely limit availability and resource headroom. No persistent evidence receipt backing, interrupted-owner recovery, actual hosting, issuer provisioning or full production capability acceptance. No user-facing changes.

## Architecture

```mermaid
flowchart TD
 T[Private transfer factory] --> O[Exclusive anchored invocation]
 C[Private cleanup factory] --> O
 O --> A[Prepared authority and active lease]
 A --> S[Scope provision and broker]
 S --> F[Fenced transport and canonical authorization]
 F --> E[Independent terminal and outcome evidence]
 E --> V[Certification and settlement]
 V --> R[Retire full sealed evidence]
 R --> X[Release exclusive owner]
```

## Cause and solution

Existing components did not share a concrete invocation lifecycle; the edge can convert failure into a normal Response. Compose them under one owner and record settlement separately from HTTP status, only return after full retirement. Do not use an HTTP success or absent lease as independent proof.

## Implementation sequence

1. Add shared composition and exact manifest binding (this increment).
2. Compose separate transfer and cleanup entry factories with mandatory trusted authorization and evidence dependencies (this increment).
3. Establish actual independently durable backing and real evidence retention, canonical target proofs and recovery of interrupted ownership; assess provider terminal guarantees. Do not activate if impossible with existing resources.
4. Integrate final existing production entrypoint only when prerequisites are satisfied. Preserve current UI and hidden filenames; manual changes only if actual user workflow changes.
5. Defer testing and bug fixes until finished-product checkpoint as requested.

Source untested and inactive. No new infrastructure, credentials, provider operations, migrations or feature gates. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
