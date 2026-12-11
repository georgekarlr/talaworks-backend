# Closed D3 private transaction contracts

## Goal and decisions
Consolidate fixed workflow-specific transaction inputs and outputs and the shared private scope validator. Do not extend the ordinary D2 signed RPC inventory or enable any D3 mutation. Preserve the previous hard-off flag, insert guards, shared budget and exact workflow ownership. No new table or new grant.

## Before / after and cause
Previously the D3 stored-target and publication interfaces existed but there was no common private scope validation or typed claim/dispatch/observation linkage. The new source defines five separate future operation contracts (claim, spend, observe, storedTarget, publish) and a closed SQL scope helper. Existing authenticated proof inventory has no D3 operations; the generic transaction context by itself is insufficient. The validator therefore is unregistered with every external execute privilege revoked, and cannot pass the existing hard-off transfer gate.

## Architecture
```mermaid
flowchart LR
 A[Future exact signed D3 operation] -. not registered .-> S[Closed scope validator]
 S --> B[Shared budget lock]
 S --> W[Workflow ownership / revision / field / binding]
 W --> C[Claim projection]
 C --> D[One dispatch intent]
 D --> O[Positive observation projection]
 O --> V[Existing read-only integrity preparation]
 V -. future atomic transaction .-> P[Publication receipt]
```

## Specific logic
- Scope helper checks existing authenticated transaction context, actor and session, gate, organization/group/application/visit eligibility, step and unit, current editable state and revisions, original reservation receipt and object identity, expiry, registered destination, fingerprint, sealed form field and conditional visibility. Global budget lock precedes domain locks. Current visit and unit revisions must equal the reservation's original revisions plus one; intervening edits deny instead of silently rebasing. This conservative choice requires a later product decision about reservation lifecycle and re-reservation.
- The proposed claim projection binds exact scope, actor/session, reservation, immutable object, destination, declared MIME, digest, expiry and the existing 5,000,000-byte single-transfer ceiling. Dispatch and observation projections require the same attempt, operation, intent and destination. A stored target must match the pinned claim and positive observation. No provider HTTP, credential, dispatch or automatic repeat is supplied.
- A future private wrapper must authorize the precise operation-specific signed envelope and nonce, not merely the generic transaction context. The SQL helper does not grant permission to spend or publish. The port types specify acknowledged durable transaction semantics but contain no concrete implementations or runtime calls. Positive provider provenance, cross-domain generation uniqueness, exact receipt replay, terminal accounting and recovery must still be implemented; no unconfirmed receipt is treated as committed.
- The existing 63-table / 51-metered-table candidate and four completion reserve tables are unchanged. Hard enforcement remains off.

## Implementation sequence
1. Preserve existing signed inventory, hard-off gates, D2/D3 registry and ledger.
2. Add closed private scope validator and composable typed transaction interfaces with strict projection checks.
3. Reconcile operation-specific proof and actual private claim/spend/observe implementations, binding evidence and global generation identity. Do not remove the hard-deny guards until an approved compatible integration exists.
4. Implement immutable publication record and atomic revision/receipt transaction, D3 transfer completion hold and exact replay; reconcile sealed-version destination writer and D3 multipart.
5. Complete remaining backend/frontend source, then consolidated testing and correction.

## UI and limitations
Existing workflow UI and guide unchanged; no filename exposure or new endpoint. No tests, CI, build, database access, migrations, provider operations, grants or deployment. The validator and contracts are source-only, not a functional transfer transaction service. Actual signed wrappers, private mutation implementations, atomic publication, SQL permissions and runtime compatibility remain unresolved and unverified.
