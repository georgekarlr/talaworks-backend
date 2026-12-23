# D3 Phase 44B — authenticated recovery custody chain

## Verified baseline
Phase 44A 54b57617fc2095b83f80867c1b0ad20f98aa50cc; CI 49464752836 passed 584/584 tests in each Node matrix and six of six PostgreSQL rehearsals. Current logical restore accepted and internally valid stale restore rejected.

## Goals and decisions
Introduce a separate Ed25519 recovery custodian, signed ordered seals and a separately retained expected custody head. Keep the existing full archive review and read-only historical result. Use disposable, pre-restore issuance and no live credentials, external services or release activation.

## Cause / before and after
An unsigned recovery seal can be replaced; even an authentic old signed seal can be replayed. Bind custodian identity/key, stream, sequential revision, exact seal and previous receipt digest in canonical signed statements. Require the independently retained latest head digest and revision. A restored database cannot choose the expected seal or substitute a shorter signed chain.

## Architecture
```mermaid
flowchart LR
 S[Verified source seals for revisions 1 and 2] --> W[Restricted one-shot synthetic custodian]
 W --> P[Separately retained custody key and latest head]
 W --> R[Public signed receipt chain]
 D[(Restored pin DB)] --> V[Full archive replay]
 P --> A[Signature and custody chain verification]
 R --> A
 A --> V
 V --> X[Historical reference or reject]
```

## Implementation
1. Add strict canonical custody signing message and record digest, bounded sequential chain verification, independent expected head comparison and composed restore review.
2. Derive both source seals before any restore. Issue two signed receipts with an ephemeral separate key in a one-shot permission-restricted Node process; no serialized private key.
3. Split public records and latest head into separate files outside the database dumps. Verify the pin and ledger before use; never derive the expected head from restored data.
4. Verify current actual restored data, reject stale actual restored data and reject authentic shorter receipt chain under latest retained custody pin.
5. Add four Node regressions and verify exact commit CI.

## UI and manual
Reuse existing composable architecture; no new UI, filename display, user-facing logic or manual change.

## Limits
Synthetic custodian is same host/OS owner and receives source-derived seals, not independently observed events. Node permissions restrict ordinary APIs, not malicious code or OS-level access. The separate read-only pin file is not independently administered, authenticated externally or rollback-proof; a simultaneous rollback of the trusted custody pin and data defeats detection. No trusted timestamps, durable independent signer, key rotation/revocation, cross-host backup or physical restore. Execution remains disabled. Next: define operational custody and recovery acceptance gates before any real external configuration. Release remains NO-GO.
