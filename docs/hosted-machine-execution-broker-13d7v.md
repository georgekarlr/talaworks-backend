# 13D7V — hosted execution broker orchestration

2026-12-09. Predecessor 13D7U 32f8b084ee6ba84801044303b49b0479b3bdd5d1. Existing production target only. Source implementation, not registered or deployed. No CI, builds, routine testing or live verification in this increment.

## Goals, decisions and before/after

Before: the hosted transfer Worker used an abstract broker interface, while the execution authorization and ledger could record intents but did not authorize real effects. After: [hosted execution broker](../src/workers/hosted-execution-broker.ts) implements that interface using existing authorization and ledger components and a mandatory private fenced-transport port. No synthetic provider effects, raw fetch fallback, new package, paid service, public endpoint or UI change.

## General and specific logic

- Pin authority identity/epoch, exact active lease, actor/session, method/path and reviewed manifest digest. Operation digest covers route/lease metadata; it is not a digest of the original browser body. Each outbound call binds method, normalized HTTPS URL, headers and materialized body bytes to its unique sequence with domain-separated HMAC-SHA256. The 32-byte server-only intent key is a new proposed secret input, not provisioned. Keep it separate from existing Auth keys; do not store raw tokens, passwords or payloads in the ledger. The trusted owner must bind the manifest digest to actual destination configuration.
- Obtain a dedicated pre-existing ledger for the exact operation, never bootstrap missing state or reuse an occupied ledger. Register via existing authority/witness checks, admit sequential outbound calls (max 64) and record the durable outstanding intent before passing it to the fenced transport. Refuse unsupported fetch shapes, redirect following, invalid scope and expired/cancelled work. Existing adapters use URL strings and materialized JSON/bytes; validate compatibility at the completed-product checkpoint.
- Fenced transport contract: independently enforce the exact durable intent, current lease/epoch, manifest, request digest, allowed provider operations and nonexpiring close gate at the actual dispatch point; return a bounded, fully collected response and exact call receipt. Transport must not retry or persist secrets. No implementation of this cross-service guarantee is supplied. The broker trusts its private receipt, not an HTTP status or caller assertion. Independent verifier remains required.
- Record one acknowledged or unknown observation; never retry a lost start, dispatch, observation or close acknowledgment. Close the transport gate before the ledger freeze. A missing or uncertain acknowledgment fails closed; outer authority quarantines the lease. No release or reopening method is introduced.
- After a successful application callback, require no in-flight local call and at least one acknowledged call; freeze, invoke existing independent certification, read sealed ledger evidence and only then return to outer admission for its separate settlement decision. Local callback completion or a frozen ledger is not actual provider cessation. Failed or unknown work is not automatically recovered. Failure attempts a single close/freeze; if unacknowledged, operator recovery remains blocked.
- The sequential call limit, request-body copying and required transport response buffering impose memory/latency overhead. This is a conservative source boundary, not a measured hosted capacity or a complete transport implementation.

## Architecture

```mermaid
flowchart TD
 A[Transfer edge active lease] --> B[Hosted broker orchestration]
 B --> C[Authority and witness observation]
 B --> D[Dedicated execution ledger]
 D --> E[Outstanding exact call intent]
 E --> F[Mandatory private fenced transport port]
 F -. unavailable until implemented .-> G[Authorized provider operation]
 F --> H[Exact observation receipt]
 H --> D
 B --> I[Close gate then freeze ledger]
 I --> J[Independent recovery verifier]
 J --> K[Sealed evidence]
 K --> L[Outer admission settlement authority]
```

## Cause and solution

The existing intent authorization explicitly returns recorded-not-dispatchable. A local latch or double observation cannot fence remote calls. Add the actual broker orchestration, but keep dispatch contingent on a distinct enforceable transport implementation. Never use the synthetic broker or ordinary global fetch as a substitute. The port must prevent all competing/legacy execution and preserve closure through durable settlement; the current source does not establish those properties.

## Implementation sequence

1. Implement hosted broker orchestration, per-call intent digest and one-shot observation/freeze/certification flow (this increment).
2. Continue separate cleanup admission and private invocation, reusing the broker contract without sharing transfer credentials.
3. Complete exact local-classified route coverage and actual private transport/witness/ledger provisioning design. Independent rollback domain, provider-side cessation and atomic dispatch fence are unresolved hard prerequisites; do not activate until they are enforceable.
4. Integrate complete source into the existing production target, with product testing deferred until finished. No unsafe SQL draft execution or removal of interlocks.
5. Preserve existing UI, hide filenames and update user manual only for actual user-facing changes. No manual change in this phase.

No deployment, migration, infrastructure provisioning, secret creation, CI, tests, builds or live verification. Source untested. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
