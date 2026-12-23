# D3 Phase 42A — authenticated witness boundary rehearsal

## Verified baseline
Phase 41 commit 8c398e65168fedd46f37cf6d5b0ccda848ae2013: CI run 49386719152 passed 565/565 on both Node versions and all six PostgreSQL suites, including paired pin CAS.

## Goals and decisions
Replace the unsigned expected inventory commitment on the composed fixture advancement path with an Ed25519 witness attestation. Pin a separate witness identity and public key before publication readback, persist witness receipt digest atomically with paired pins, and keep all execution disabled. No production signer, endpoint, secret, provider access or deployment. This is an authentication contract and rehearsal, not an operational trust service.

## Specific cause / before and after
Previously an independently supplied but unauthenticated expected count/head could be forged if its source was not trusted. The new domain-separated canonical signature binds witness identity, stream/issuer, exact prior checkpoint and inventory, next checkpoint and inventory, winning proposal, both snapshot digests and bounded validity. Reject wrong key, issuer-key reuse, stale/future signature, mismatched proposal or materialization and coherent omission under the signed commitment.

## Architecture
```mermaid
flowchart LR
 W[Ephemeral independent test witness] --> A[Signed transition statement]
 P[(Independent witness + paired pin DB)] --> V[Offline signature and anchored review]
 A --> V
 R[(Publication readback)] --> V
 V --> C[Atomic CAS + witness receipt digest]
 C --> P
```

## Implementation
1. Compose a strict canonical message and public-key verifier using Node crypto; do not expose a signing or I/O API in runtime code.
2. Generate distinct ephemeral witness key and two signed expected transitions from the synthetic plan before publication DB initialization; retain public data only.
3. Read witness key from independently initialized immutable anchor, verify signature and freshness, then invoke existing materialized and inventory review. Bind both materialization digests and exact winning proposal.
4. Persist witness digest with paired pin in existing CAS and exercise existing rollback, race, restart, stale and unknown rejection paths. Add five pure regression tests.
5. Re-run exact commit CI before marking verified.

## UI and manual
Reuse existing composable architecture. No user-facing behavior, filename display, UI change or manual change.

## Limits and next
Same process generates synthetic expected data and witness key; same host and privileged fixture owner. No independent administrative custody, authenticated transport, trusted clock acquisition, live allocation completeness, key rotation/revocation, or rollback-resistant external store. PostgreSQL stores the witness digest but does not validate signatures or authenticate caller; privileged bypass remains possible. No production release approval. Next: operational separation and externally retained authenticated evidence, not automatic activation.
