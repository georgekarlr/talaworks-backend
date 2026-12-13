# D3 distributed writer fencing — architecture decision candidate

## Goals and non-goals
Provide an independently trustworthy, durable barrier against provider mutation for one exact physical object before cleanup can acquire a spend. The existing verifier consumes signed attestations; it cannot establish global quiescence. No authority issuer, deployment, database schema, service binding or signature key is implemented here. Never activate cleanup using this plan alone. Keep recovery separate from cleanup and storage capacity separate from database completion reserves.

## Decision
Prefer a transactional authority with a durable object-scoped admission journal over a worker-local counter or time-based lease. Evaluate a private central PostgreSQL-backed authority because the existing storage object identity and dispatch ledger are transactionally scoped; deployment and schema are NOT selected or approved yet. All provider writers must participate in one admission boundary. A separate signer reads only verified durable state through a private authenticated service; cleanup holds only the pinned public key. No fallback when any writer cannot be covered. For BYOS, customer/out-of-band writers cannot be excluded merely by scoped application credentials; if exclusivity cannot be demonstrated, no positive attestation is available for that destination.

## Current versus proposed
Current: SQL freeze can forbid future application operations, but admitted provider calls, reusable upload tokens and workers that time out may still have effects. Existing signed verifier checks the authenticity and freshness of claims but does not establish them.
Proposed: every provider mutation first registers a durable permit bound to the physical identity, then marks dispatch before the request can leave; fencing and admission serialize through the same scope lock. Only positive terminal evidence or provable never-dispatched retirement closes a permit. Unknown or late outcomes remain held across restart. A durable fence is not released by expiry, client abort, lease expiration or a missing listing.

## General architecture
```mermaid
flowchart LR
 W[All D2 / D3 / maintenance writers] --> A[Atomic writer admission]
 A --> J[Durable scope + operation journal]
 A --> P[Restricted provider transport]
 P --> J
 C[Cleanup request] --> F[Exclusive scope fence]
 F --> J
 J --> R[Independent evidence review]
 R --> I[Private signed attestation issuer]
 I --> V[Existing pinned verifier]
 V --> K[One authorized cleanup mutation]
 K --> T[Positive evidence + terminal settlement]
 T --> J
```

## Specific scope and durable records (proposal, not SQL)
- Physical scope: authoritative registry object ID + destination ID + immutable provider account/bucket/prefix binding fingerprint, including mode. Resolve all aliases from the canonical registry before admission; reject unknown or conflicting bindings. Job ID, operation ID and actor/session bind authorization, not the mutual exclusion identity. Repeated jobs for the same physical object share the fence scope. Destination rebinding/key rotation must not create a bypass.
- Scope record: unique physical scope, monotonic fencing epoch, state open / closing / fenced / terminal, durable fence ID, exact authorized cleanup job, binding revision and audit timestamps. No automatic reopen on timeout. Reopen policy requires independent review and must never authorize retired object reuse.
- Operation journal: immutable operation identity, scope/epoch, writer role, operation class, exact request digest, admission record and append-only transitions. Proposed states admitted, dispatched, positively concluded, proven never dispatched, uncertain. Do not accept process death, absent local state or expired approval as proof of conclusion. No duplicate operation may become a second provider mutation.
- Atomic admission: lock physical scope, require open state and exact current epoch, validate canonical destination and writer identity, record the permit before returning. Before provider dispatch, atomically record dispatch and verify current authorization; if a fence has closed admission but an operation may have left, retain it as outstanding until independently proved drained. The authority must account for the entire lifetime of admitted provider requests and any upload authorization token usable outside the request. Do not hold a SQL transaction open across network calls.
- Fencing: atomically deny new permits, reserve one stable fence ID and exact cleanup job, retain every outstanding admitted/dispatched/uncertain permit; only transition to fenced if all prior permits have positive closure and all writer routes and credentials are independently shown exclusive. An authority that cannot prove provider-side quiescence returns unavailable; it does not mint a best-effort proof. A revoked operator, changed binding, unknown permit, stale observation, service outage or incomplete inventory is a denial.
- Attestation: existing v1 challenge includes issuer, nonce, exact removal-target digest, actor/session and requiredUntil. Independently validate authenticated caller, exact target, current authorization and stable durable fence; claims writerFenceDurable, priorWritesDrained and noExternalWriters must be derived from reviewed state and operational evidence, never from client booleans. Sign only a fresh, bounded, domain-separated response using a private Ed25519 key held by the issuer. Repeated verification retains the same fence ID; use current verifier's expiry and five-second request bound. Do not implement signer until authority and operational trust evidence are approved.
- Cleanup: existing signed spend is one-use; only exact cleanup job and provider lane may mutate while fenced. Revalidate fence before mutation and after positive absence confirmation. Keep capacity held on ambiguous response. Positive terminal evidence and quota settlement remain independent from fencing; do not reopen ordinary writes after removal. A failed proof cannot release a reservation.

## Writer integration inventory (source review targets, not a complete deployed topology)
| Family | Existing source boundary to inspect and integrate |
|---|---|
| D2 single transfer including applicant and output | b2-private-store.ts, canonical-single-transfer.ts, user-storage-transfer-runtime.ts, attachment-runtime.ts |
| D2 multipart start/part/finish | b2-multipart-store.ts, canonical-multipart-transfer.ts, multipart-runtime.ts, multipart-orchestrator.ts |
| D2 deletion/cancellation/recovery maintenance | attachment-cleanup.ts, output-cleanup-coordinator.ts, b2-multipart-cleanup-store.ts, multipart-cleanup-runtime.ts, byos-cleanup-worker.ts |
| D3 single and multipart transfer | workflow-attachment-provider-runtime.ts, workflow-attachment-multipart-runtime.ts, workflow-storage-serving-composition.ts |
| D3 exact cleanup | workflow-attachment-positive-removal-adapter.ts, workflow-attachment-signed-removal-runtime.ts |
| All worker and Node entrypoints / credential custody | user-storage-serving-composition.ts, server.ts, compatibility-entry.ts, attachment-runtime-config.ts, byos-cleanup-config.ts |
| Non-application writers | External owner credentials, provider console, lifecycle rules, replication, integration jobs, old worker versions and outstanding upload authorization; deployment inventory required |
Every mutation path and credential/token issuance path must be reconciled, including legacy and unmounted candidates. Listing, readback and metadata operations are not proof that writers have drained. Actual provider behavior and topology must be independently verified; this file inventory is not exhaustive certification.

## Implementation steps and acceptance criteria
1. Complete isolated environment and synthetic schema validation. Decide authority persistence, trust/custody and physical-scope identity against actual catalog. Inventory all mutations and external writers. Do not change gates.
2. Define pure transition contracts and property tests; then design reviewed transactional journal and access controls with exact tenant/identity keys, metering, retention and immutable history. Review lock order and concurrency with existing budget and object registry locks. Do not install schema before review.
3. Integrate all writer adapters into a shared durable admission interface. A missing permit denies provider mutation. Test concurrent admission vs fence, crash after permit, crash after dispatch, late provider acknowledgment, repeated requests, partial multipart, stale epoch, cross-tenant/alias conflict and restart. An unknown operation must continue blocking attestation.
4. Implement independent evidence verifier and signer only after exclusivity is established. Test signed challenge binding, stable fence, replay/expiry, missing drainage, missing writer coverage, out-of-band key and provider-token scenarios. Test no signature on any unknown state. Prove that the issuer cannot rely on its own assertion.
5. Run isolated end-to-end cleanup simulation without real deletion, validate spend/evidence/settlement separation, accounting rollback, no automatic retry and no release on uncertainty. Review provider contract and keys in separately approved nonproduction environment; no provider calls here.
6. Independent release review of actual durable fencing, provider behavior, credential custody, observability and rollback before any activation. No UI redesign; only availability and documented workflow behavior change when a later approved release occurs.

## Remaining unresolved decisions
Actual authority deployment location, transactional schema, writer permit close evidence, provider guarantee for in-flight requests and reusable credentials, external/BYOS writer exclusivity, maintenance route coverage, key custody, retention/quota cost and recovery policy are not proven. No implementation can honestly attest to noExternalWriters or priorWritesDrained until those are solved. Keep the feature disabled even if the existing signature tests pass.
