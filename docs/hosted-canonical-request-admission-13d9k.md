# 13D9K — durable canonical request admission

2026-12-10. Predecessor 13D9J 3428478963ab713786f2415f83d14911095446c2. Source-only. No Google Drive, CI, tests, builds, live verification, SQL execution, credential changes, deployment or new live infrastructure.

## Goals and decisions

Before: serving candidate accepted an arbitrary injected admission adapter; machine and provider transports were retained outside the request scope. After: private SQLite Durable Object request authority, fixed private binding protocol and per-request revocable identity/machine/provider transports. Reuse the existing admission reducer and SQLite transaction port; separate v2 state version and authority identity to prevent adoption of the old strict hosted state. Option B local request-completion semantics only, not an independent terminal evidence issuer. No public route, binding registration or automatic state initialization. No frontend changes or manual update.

## General and specific logic

1. Private singleton authority: explicit authority ID, configured request limit 1–2 (source ceiling, not selected live value), lease 1–300s, one actor across read/write, monotonic fence, exact active lease. Atomically acquire and begin using existing reducer and durable sync before reply. No renewal, expiry release or reset; expired leases become quarantined, lost grant acknowledgment retains the slot. No cleanup lane in this authority. Missing state and invalid schema/clock fail closed. Fresh offline seed payload helper only; actual exclusive namespace provisioning and initial row installation must be established before activation. No request bootstrap or recovery of missing state.
2. Private serving binding: fixed internal origin and transition path, bounded JSON request/response, exact acquire/observe/complete/quarantine actions, no generic proxy or public HTTP handler. Binding must designate a single trusted object exclusively accessible by reviewed serving Worker, no caller-chosen object IDs. Deployment configuration and actual private binding are not supplied. Request-level authority trusts its exclusive host to attest local completion; this intentionally differs from strict v1 independent settlement. Does not certify external remote termination or permit quota reclaim.
3. Integrate candidate edge before body collection. Reverify actor, require durable acknowledged lease, bind local scope to exact lease object. Construct canonical runtime and HTTP bridge per request; capability-only composition receives deny-fetch. Route-bound admission checks remain, no old-runtime fallback. Before each outbound identity/machine/provider call check current durable lease and local deadline, fixed host/path/method inventory, exact existing adapter validation. Only one in-flight call, at most 64 calls, bounded response collection, no redirects or automatic retries. Close local scope before durable completion, return buffered application response only on acknowledged release. All exceptions, transport errors, 5xx, invalid framing, deadline or outstanding calls poison scope and retain quarantine; completed bounded 4xx may release local request slot if the application returns normally and no I/O uncertainty occurred. No expiry recycling. App response status is not proof of provider outcome. Canonical SQL still governs one-use operation permission and physical/admission hold. Poisoning can block later attempt observations; durable spent intent remains held.
4. The authority class is source only; no Cloudflare namespace, seed, binding or production entrypoint registration. No actual limits selected. Conservative serialization and buffering can increase memory and subrequest count; exact provider/header compatibility and Worker resource headroom not established. Initial auth verification and client response delivery are outside distributed lease; existing local rate/concurrency and bounded response collection cover their respective scopes, not globally bounded authentication/egress. No claim of whole-provider terminal state or rollback immunity. Local request completion does not prove a provider has ceased processing; independent canonical operation holds are mandatory. Quarantine intentionally reduces availability; no automated operator reclamation or rollover.
5. Remaining hard blockers: consolidate prior D2/13D7 schema, owner/RLS/effective ACL and legacy writer retirement, actual machine issuance and reviewed credentials, historical inventory, budget/retention/restore policy, actual exclusive DO binding and offline provisioning, resource headroom. Destructive cleanup remains ungranted and denied in 13D9J; no independent terminal proof. Existing production compatibility entrypoint unchanged.

## Architecture

```mermaid
flowchart TD
 U[Existing UI] --> E[Storage edge and live actor]
 E --> A[Private singleton durable request authority]
 A --> L[Active exact lease]
 L --> R[Per-request canonical runtime]
 R --> T[Revocable bounded identity/machine/provider transports]
 T --> D[Canonical DB attempt and provider operations]
 R --> C[Bounded response and local scope close]
 C --> S[Durable request completion]
 T -->|Uncertain| Q[Quarantined request plus canonical holds]
 D --> H[Independent physical and attempt accounting]
```

## Cause and solution

An isolate-local count does not bound requests across deployments, and a reusable raw fetch permits work to escape a request lifetime. Persist an exact request lease before normalizing body, recheck every outbound call, restrict and revoke transports, and release only after acknowledged local completion. Do not conflate request admission with remote cessation or physical quota release.

## Implementation sequence

1. Private durable request authority and seed payload (this increment).
2. Scope-aware admission and fixed transport inventory, integrate into existing candidate (this increment).
3. Resolve actual hosting/DB prerequisites with explicit deployment owner decisions, especially exclusive binding and provisioning, machine credentials and full legacy cutover; do not add speculative activation flag. If those remain unavailable, stop at inactive candidate rather than claiming finished product.
4. Production activation only after prerequisites and resource assessment; finished-product testing and bug fixing at requested checkpoint. Preserve existing UI and update manual only when workflow changes.

Untested inactive implementation. No live binding, environment, quota, credentials, schema or deployment changed.
