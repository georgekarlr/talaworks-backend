# 13D7Y — private fenced transport composition

2026-12-09. Predecessor 13D7X d16169d96676adc55ac54247918822e0b7df9b07. Source-only implementation. Existing production target, no CI, tests, builds, live verification or deployment.

## Goals, decisions and before/after

Before: broker had an abstract dispatch and close port. After: dedicated durable gate, purpose-specific provider operation policy and private transport implementing that port, with a mandatory trusted cross-store coordinator. No default global fetch, public route, retries or automatic state initialization. Not a completed hosted fence: actual coordinator and independent evidence still absent.

## General and specific logic

- Dedicated pre-existing gate record binds canonical scope digest, monotonic clock, latest spent sequence/revision/intent and permanent close ID. Each transaction acknowledges exact one-time claim before network dispatch; missing or uncertain state denies. No reset, reopen or repeated close. Expiry blocks starts, not close. Store must use isolated durable transaction semantics. Explicit seed helper is not a provisioning service.
- Transport pins purpose, authority, epoch and manifest. Reconstruct and independently recompute broker HMAC over exact normalized URL, method, header pairs and copied body bytes. Reject unsupported shapes, duplicate headers, invalid lengths, credential-routing headers and redirect following. Only existing Auth/JWKS, narrow ordinary storage RPCs, operational machine RPCs and known B2 operation patterns; no probes, general user-management RPCs, arbitrary origin or transfer/cleanup interchange. Reuse the machine RPC inventory rather than duplicate it. Existing provider-specific target/credential checks remain necessary; hostname/path allowlist is not target authorization.
- Mandatory coordinator authenticates private caller, binds exact job/target and credential scope, serializes actual dispatch and closure against authority, epoch, ledger and recovery changes. Its dispatch callback must run exactly once while the exclusive fence is held, including durable claim and outbound initiation. Close must be possible for expired leases. No standalone raw-fetch adapter or local-lock substitute. Existing code cannot enforce these cross-store properties independently; coordinator implementation and trusted provisioning remain required.
- Network transport explicitly injected by trusted host; no retries. Collect bounded response bytes, reject redirects/encoding/length mismatch, preserve only required provider metadata and compute keyed response digest. Acknowledgment is an observation, not proof of remote cessation. Close gate before ledger freeze; separate recovery certification and admission settlement unchanged. Lost claim, dispatch or close acknowledgment remains uncertain.
- Source decisions: conservative response limits and header projection; additional byte copying and sequential coordination can increase resource use. Exact adapter compatibility and resource headroom are untested. Gate stores scope/intent digests rather than raw credentials, payloads or original names.

## Architecture

```mermaid
flowchart TD
 B[Hosted broker] --> P[Exact outbound digest and provider policy]
 P --> C[Mandatory private cross-store coordinator]
 C --> G[Durable one-use dispatch gate]
 G --> F[Injected provider transport]
 F --> R[Bounded response and digest]
 R --> B
 C --> X[Permanent close gate]
 X --> L[Ledger freeze]
 L --> V[Independent terminal evidence]
```

## Cause and solution

Earlier intent recording was not itself dispatch authorization. The new transport validates the same intent digest and spends a durable one-use claim before dispatch. A durable local gate does not prove atomic fencing against external authority changes or remote terminal execution. Retain mandatory independent coordination rather than claiming a SQLite transaction covers provider effects.

## Implementation sequence

1. Reuse operational machine RPC inventory; add purpose-specific outbound operation policy (this increment).
2. Add durable dispatch gate and concrete transport orchestration with required coordinator (this increment).
3. Implement independently anchored recovery/witness and actual cross-store coordination, gate provisioning and operation-specific terminal proof. Keep provider dispatch inactive until enforceable.
4. Implement private operator job authorization and final production composition with accurate capability publication; preserve credential isolation.
5. Finish product, then defer testing/bug fixing to existing production target as requested. Adapt current UI, keep filenames hidden and change manual only when user-visible behavior changes.

No new infrastructure, secrets, package, migrations, provider mutations, deployment or feature gates. UI and user manual unchanged. Source untested. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
