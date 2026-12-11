# D3 signed transaction and request-owned runtime

## Goals / decisions
Connect the six closed D3 operation contracts to the existing private SQL bodies and receipt lookup, retaining the D2 inventory. Reuse the existing private proof key and nonce ledger with a separate HMAC domain, exact D3 operation names and payload fields. No key provisioning or public RPC. Keep the hard-off transfer and accounting constraints.

## Cause / before and after
Previously D3 SQL routines had no operation-specific proof boundary, and the stored-target port omitted the explicit attempt identifier required by SQL. New source defines exact signed payloads, a separate signer and closed SQL dispatcher, plus request-owned injected transport composition. Stored-target calls explicitly bind the pinned attempt. This is not an operational storage service.

## Architecture
```mermaid
flowchart LR
 R[Trusted request context] --> S[Fixed D3 signed operation]
 S -. unregistered transport .-> D[Closed private dispatcher]
 D --> C[Existing private D3 transactions]
 C --> V[Shared readback verifier]
 V --> P[Publication receipt]
 C --> Q[Separate exact receipt lookup]
```

## General and specific logic
- Claim, spend, observe, storedTarget, publish and receipt use exact operation names and fields matching SQL. D3 proof domain is separate from the D2/recovery domain; the existing key/nonce storage is reused without provisioning. SQL verifier retains authenticated issuer/session/actor, expiry, nonce and constant-time MAC checks; the dispatcher restores the prior transaction context. All new functions are revoked from external callers. Existing hard-off gate denies dispatch before proof processing.
- Request-owned runtime pins actor/session, request, destination descriptor and manifest, rechecks verification before/after transport and uses a one-way state sequence. Failure poisons that instance, no automatic mutation retry. Positive evidence must be supplied by a future trusted provider adapter. The runtime itself does not perform writes to the provider or construct a live transport.
- Publication uses exact pinned attempt and positive observation on both stored-target reads, shared integrity verification, then signed publication. Receipt-only request is separate and read-only with exact projected revision and content checks; attempt and expected metadata must originate from trusted server data. Internal claim/observation results must never be exposed to browser.
- Existing 66-table / 53-metered-table / five-reserve schema unchanged. No new capability, route, UI or manual behavior. No filename exposure.

## Steps
1. Define fixed operation inventory and separate signing domain.
2. Reuse existing SQL verifier and transaction context logic under new private function names, exact payload key/shape check and fixed dispatch cases.
3. Compose the injected request runtime, bind actual attempt ID to stored-target and publication operations, add receipt-only path.
4. Reconcile verified provider adapter, authoritative workflow destination selection, sealed-version publication binding, workflow form attachment completion and actual trusted transport. No gate review until all dependencies and source compatibility are reconciled.
5. Complete remaining product source before consolidated testing and corrections.

## Limitations
No tests, build, CI, database access, migration, grants, key changes, provider calls or deployments. Source-only private dispatcher has no external caller and cannot pass hard-off gate. Actual signed key compatibility, SQL ACLs and runtime integration are unverified. The runtime relies on trusted injected sign/transport/verification/reader and positive evidence; does not establish their provenance itself. D3 single-transfer limit remains 5 MB, multipart and recovery pending. Prior transaction port interfaces remain as historical source; the new runtime uses explicit attempt binding instead. The receipt path requires trusted metadata and is not a general history endpoint.
