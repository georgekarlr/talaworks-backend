# D3 release readiness — phase 2: pure writer fencing transition model

## Goal and decision
Implement a composable deterministic review model of the phase 1 design without introducing an operational authority, new database relation, credential, signer, network, provider mutation, or deployment route. The model replays a complete ordered event list; it never trusts an externally supplied state snapshot. Its evidence digest fields are syntactically validated references only, NOT proof. This module must not be used to authorize provider operations or sign attestations.

## Specific cause / before and after
Previously the authority lifecycle existed as design prose only. The new review function models open -> closing -> fenced -> terminal; individual writer permits progress admitted -> dispatched -> uncertain or concluded, and admitted -> never-dispatched only with a referenced closure record. Start fence increments the epoch and denies new admissions and dispatch. Historical admitted/dispatched/uncertain operations remain outstanding until explicitly reconciled, including after serializing/replaying the journal. No expiry, automatic reopening or retry. A review-state fenced transition requires no outstanding writers and a coverage record reference. Terminal review requires the exact prior single-use cleanup spend and terminal receipt reference; it does not itself settle quota or perform a deletion.

## Architecture
```mermaid
stateDiagram-v2
 [*] --> open
 open --> closing: begin fence / increment epoch
 closing --> fenced: all permits closed + coverage reference
 fenced --> fenced: record exact spend once
 fenced --> terminal: matching terminal receipt reference
```

## General and specific logic
- Validate an exact canonical scope tuple with organization, registry object, destination, binding mode and fingerprint. This is a review key, not a physical alias resolver; registry identity and global uniqueness must be independently enforced in persistence. Events require exact field inventories, scope, contiguous sequence and current epoch.
- Four writer families and seven operation classes include upload-token issuance; a reusable token must remain outstanding until trustworthy evidence proves it cannot lead to further writes. Reject duplicate operation ID, duplicate dispatch, wrong digest, unknown role/class, stale epoch and cross-scope event. Closing permits may reconcile old admitted operations using a current-epoch journal event. No new mutation can be dispatched in closing/fenced/terminal.
- Bind fence to fence/job/actor/session IDs throughout. Coverage, closure and terminal digests cannot be replaced by boolean flags, but valid-looking digests alone prove nothing. The future authority must independently retrieve and validate every referenced record, authenticate writers and operators, serialize events, prove complete journal history and resolve physical aliases before a decision. A synthetic journal is not a security boundary.
- Cleanup spend projection is one-use, distinct from existing writer IDs in this scope. Terminal receipt must bind the same operation and intent digest. Any additional event after terminal fails closed; no reopen policy is provided. This mirrors existing separate settlement contracts; no live spend/release logic is added.
- Return frozen snapshots and immutable writer/fence/spend projections. Replay cap 4096 events is a review-only bound chosen for this implementation, not a durable lifecycle limit. Future persistence must address storage accounting, global identifiers, checkpoints/compaction and overflow without dropping unresolved operations.

## Verification
Local Node 22.16.0, below project minimum 22.18.0: ran node --experimental-strip-types --test tests/workflow-writer-fencing-model.test.ts; 9 passed, 0 failed. Ran TypeScript 5.8.3 strict no-emit check on the standalone model; passed. Source blob d02a4ad4f9369361e851bbfc508cbb274b4dce60; test blob 6fccc1396dee82b199a825586ff86f589abd0c6c. The ninth test covers 28 writer role/class combinations. These are isolated deterministic review tests, not simultaneous transaction or restart durability tests. No full checkout/build or PostgreSQL available.

## Next implementation sequence
1. Review the persistence contract against actual canonical registry and quota tables. Define a unique physical scope and operation journal, composite tenant/identity constraints, atomic lock ordering and append-only event requirements. Ensure aliases and rebinding cannot bypass a fence.
2. Add only an inactive transactional schema candidate after actual dependency reconciliation, with metering, private ACLs, synthetic migration/concurrency tests and no new grants or activation.
3. Design independently verifiable closure and complete writer-coverage evidence. Provider-side uncertain operations and BYOS external writers remain blockers. Integrate every mutation/token path only under separately reviewed durable authority.
4. Test concurrent admission vs fence, crash/late reply, cross-tenant and alias rejection, journal completeness/compaction and restart in a supported isolated environment. Then independently review issuer architecture.

## UI / manual / release
No new application UI, filenames, user-facing logic or manual change. Existing flags and production forwarding untouched. Production activation remains NO-GO. The model is intentionally unmounted and cannot issue an attestation, prove drainage, invoke a provider or release capacity.
