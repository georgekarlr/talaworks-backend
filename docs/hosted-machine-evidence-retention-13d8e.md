# 13D8E — independent evidence backing interface and durable retention

2026-12-10. Predecessor 13D8D bfda718c323c45c465578a9a8e994c9f2fd0f498. Source only. No CI, tests, builds, live verification or deployment.

## Goals and before/after

Before: signed proof pairs existed only in invocation memory; ledger and archive retained the proof digest. After: private anchored receipt retention, explicit certification/settlement/release phases and read-only adapter for independent issuers. No production issuer, provider terminal guarantee or new infrastructure established.

## General and specific logic

- Add seventh operational domain (evidence) to the anchored witness and offline genesis; ten total records including owner, witness and anchor. New domain-separated witness envelope requires fresh reviewed genesis; no migration or initialization on a miss.
- Retain exact bounded terminal and canonical outcome signatures, exact challenge, proof digest and expiry before certification returns. Tokens are purpose-bound evidence assertions, not operator or provider access tokens. Retain no access credentials, raw provider responses or original filenames. Validate canonical serialization, unique scope/lease/proof, recomputed proof digest, monotonic timestamps and allowed phase transitions. Cryptographic authentication occurs in existing independent verifier; registry structural checks alone cannot authorize release.
- Settlement reads retained pair, re-fetches and verifies both exact signatures, checks the sealed successor and gate, records settlement-authorized with sealed digest and checks expiry before returning. Acknowledged release is recorded only by scope retirement after the composed authority returns released and the exact lease is absent with matching sealed scope and monotonic fence. Archive still precedes working-slot reset. Interrupted steps retain owner; authorization marker alone is not release. No restart recovery/replay or automatic cleanup.
- Private source adapter reads two exact challenge-bound receipts from independently administered ports, without minting, retrying or accepting partial receipts. Both services must authenticate callers, preserve immutable signatures, check revocation and maintain terminal barrier through durable release. Distinct ports alone do not prove independence. Actual services and canonical/terminal evidence collection remain required.
- Conservative limits: 32 entries/32 KiB, max 8 KiB per assertion; stop provisioning when retained evidence exceeds 12 KiB or any prior receipt is not release-acknowledged. No eviction. Actual capacity may be low; a scalable private archive and independently retained underlying evidence remain unresolved. Receipt expiry is checked before settlement authorization; a valid assertion does not substitute for a real barrier maintained through commit. Scope lifecycle/registry trusts the owned composition's acknowledged release call, not a public caller.

## Architecture

```mermaid
flowchart TD
 T[Independent terminal receipt source] --> V[Existing signature verifier]
 C[Independent canonical outcome source] --> V
 V --> R[Anchored evidence retention]
 R --> L[Ledger certification]
 L --> S[Exact evidence revalidation]
 S --> A[Settlement authorized record]
 A --> D[Durable authority settlement]
 D --> K[Release acknowledged record]
 K --> F[Sealed scope archive]
 R --> W[Seven-domain witness]
```

## Cause and solution

An in-memory signature pair is lost on restart. Persist the exact independently authenticated assertions before certification and preserve distinct settlement authorization and release acknowledgment phases. A persisted signature is not proof of provider cessation without an independently trustworthy issuer and underlying evidence.

## Implementation sequence

1. Add canonical retained receipt record and bounded lifecycle (this increment).
2. Anchor evidence and include fresh genesis; connect certification, settlement and retirement (this increment).
3. Add read-only independent receipt source adapter (this increment).
4. Establish actual hosted backing, independent issuers and provider terminal/canonical evidence; scalable retention and interrupted-owner recovery remain hard prerequisites. If impossible on existing resources, keep affected storage disabled.
5. Integrate existing production entrypoint only when enforceable. Then perform deferred finished-product testing and fix discovered bugs. Preserve existing UI design, filename privacy and manual unless user-facing behavior changes.

Source untested and inactive. No additional infrastructure, migrations, provider operations, credentials, feature activation or deployment. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
