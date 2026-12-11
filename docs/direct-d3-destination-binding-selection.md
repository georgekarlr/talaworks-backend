# D3 sealed-version binding and authoritative destination selection

## Goals and decisions
Bind a destination at creation of an attachment-bearing workflow version, before sealing. Preserve all old publication signatures, existing receipt shape, version immutability and advanced admission barriers. Select a single destination from the authorized immutable reservation, not a browser-selected ID. Source only: both binding and transfer gates are constrained false, no new public RPC or grant.

## Specific cause and before / after
Before: existing publication overloads always inserted a null attachment destination, and request runtime needed a caller-supplied trusted selection. After: a nine-argument private publication overload sets the destination in the initial INSERT and checks the actual enabled, verified group destination and physical binding. The eight-argument signature delegates with null; older wrappers continue through it, and replay cannot drop a bound destination. The separate D3 signed dispatcher adds resolveDestination with request only. A new injected runtime factory compares the returned descriptor to the exact trusted catalog and pins just that destination. Existing unbound workflows retain their behavior.

## Architecture
```mermaid
flowchart LR
 P[Owner publication] --> V[Sealed version with destination]
 V --> R[Immutable workflow reservation]
 R --> S[Signed authorized destination discovery]
 C[Trusted descriptor catalog] --> M[Exact descriptor match]
 S --> M
 M --> W[Request-owned workflow runtime]
```

## General and specific logic
- Existing owner, group revision, paused group, form validation, forward-route, guidance/conditions and sealing logic retained from advanced publication. Bound publication requires the dedicated binding gate and at least one actual attachment field; old overloads pass null. Replay includes destination identity. Do not retrofit sealed versions, relax version immutability or change existing unbound receipt.
- Discovery requires existing signed user context, common budget lock, active editable visit/applicant scope, exact reservation request, receipt and shared object identity, sealed version binding, field visibility, current enabled verified registered destination and matching mode/fingerprint. Exact publication receipt lookup may discover after reservation expiry only for original actor/session and matching resulting revisions. Actual claim/publish/receipt recheck independently.
- New D3 proof inventory contains seven operations; existing D2/recovery proof unchanged. Selector accepts a nonsecret descriptor catalog, rejects duplicate or mismatched entries and checks actor/session around discovery. No fallback or caller-selected destination. No actual provider adapter or transport created.
- No new tables or user-visible behavior. Existing 66-table / 53-metered relation candidate unchanged; one new disabled gate column changes logical global/control metadata only.

## Implementation sequence
1. Preserve existing publication and immutable ownership guards.
2. Add private bound publication overload, hard-off binding gate and compatible legacy delegation.
3. Add exact signed destination discovery and descriptor-matched runtime factory.
4. Reconcile closed publication caller, actual trusted provider and private transport bindings, and separate workflow admission review. Existing admission and visit guards still categorically reject attachment-bound versions; do not weaken them in this increment.
5. Complete attachment form-state validation, publication/read projections, multipart/recovery and remaining backend/frontend functionality, then consolidated testing and corrections.

## UI / limitations
Existing workflow editor and user manual unchanged. No filename exposure. No tests, CI, build, database access, migrations, grants, credential changes, provider calls or deployments initiated. Source-only SQL and TS remain unverified. The publication receipt does not expose destination ID; a future authorized owner projection/editor integration is required. Existing advanced admission barriers, hard-off constraints, unregistered private transport and provider evidence are remaining blockers. No successful live workflow attachment transfer or bound publication is claimed.
