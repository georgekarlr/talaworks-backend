# Closed D3 positive removal adapter and signed terminal commands

## Goals and decisions
Reuse the existing B2 account/bucket authorization and terminal coordinator, but do not reuse the old removal result that accepts an already absent object. Require independent cleanup-only configuration, a trusted quiescence authority, one durable spend, exact positive delete acknowledgment and post-delete absence. No credentials in the ordinary storage serving composition. No live activation.

## Cause and before/after
Previously the terminal coordinator had only injected removal and database ports; existing B2 removal treats prior absence as verified_absent. Add a strict cleanup adapter, four fixed signed operations and a private runtime composing existing terminal settlement. Retain all review-only insert denials, database gates and revoked RPC wrapper. The trusted quiescence authority remains an explicit prerequisite; no implementation assumes expiry or SQL freeze alone proves no in-flight provider operation.

## Architecture
```mermaid
flowchart LR
 A[Separate owner approval] --> T[Signed exact target]
 T --> Q[Trusted quiescence prerequisite]
 Q --> S[Durable single-use spend]
 S --> B[Scoped cleanup-only adapter]
 B --> V[Positive deletion and exact absence]
 V --> R[Signed terminal settlement]
 R --> C[Conditional capacity reconciliation]
```

## General and specific logic
1. Extend D3 proof allowlist with removalApprove, removalTarget, removalSpend, removalTerminal (27 total). Fixed private SQL command schema and types, same verified actor/session and nonce proof, both recovery/removal gates. Existing private removal routines recheck ownership/operation. No grant, no D2 changes. Existing 75 tables / 62 metered / five reserves unchanged.
2. Dedicated runtime obtains authoritative target, validates exact catalog fingerprint and selects one injected cleanup key configuration; no browser destination choice. Owner approval uses only fixed job ID and confirmation. Operator removal uses job ID; evidence generated internally. Pin actor/session and target, require trusted quiescence before spend and immediately before deletion; after exact post-delete check require quiescence again. No new endpoint.
3. Cleanup adapter uses existing B2 authorization with cleanup=true, exact private bucket, required list/delete/listBuckets capabilities and no write/retention bypass. Exact scope, eight sequential provider call maximum (authorization, bucket, two prechecks, one deletion, two postchecks = seven), 64 KiB JSON, 15s per provider call, 90s adapter deadline. Reject redirects, unknown operations, duplicate deletion, pagination, extra versions, unfinished sessions, mismatched generation, preexisting absence, errors or expiry. Return only positive acknowledgment plus exact absence. Uses bounded JSON helper; no provider token, filename or raw result reaches application.
4. Terminal coordinator binds HMAC intent/evidence and records terminal only after strict positive result and reauthorization. Ambiguous deletion stays held. No retries, absence-only release, or cleanup of committed/unfinished objects. Existing ordinary route policy does not permit these four operations.
5. Next: isolated recovery/cleanup serving, fixed route admission and bounded signed transport, trusted deployment-specific quiescence verification, job expiry continuation, unfinished-session/committed attachment lifecycle, workflow admission/owner configuration and frontend. Consolidated tests/fixes only after source implementation.

## UI / limitations
No UI or user manual change; no original filenames. No tests, CI, builds, database migrations, grants, credential acquisition, live provider calls, file deletion or deployment. All source unverified; exact SQL dependency chain, real provider behavior, authorization and quiescence mechanism need review. The existing gate and insert denials prevent live terminal execution. The private runtime takes injected trusted signer/transport/config/authority; production isolation, quiescence implementation and HTTP serving remain unresolved. A lost terminal acknowledgment or expired job retains capacity pending reviewed continuation. No operational removal claimed.
