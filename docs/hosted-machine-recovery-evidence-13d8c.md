# 13D8C — independent recovery evidence

2026-12-10. Predecessor 13D8B 819f43ea72a16b650bb82f6ffd38c0a0722e67d2. Source-only, no CI, testing, builds, live verification or deployment.

## Goals, decisions and before/after

Before: independent recovery and settlement callbacks were abstract. After: a private paired evidence signature validator and owner-scoped certification/settlement adapter. No fabricated or self-certified provider evidence, recovery endpoint, retry, owner takeover or release of uncertain calls.

## General and specific logic

- Construct a domain-separated challenge from exact execution scope digest, permanent barrier ID, frozen ledger digest, closed gate digest and all call receipts digest. Bind to current authority/epoch, lease/fence, actor/session, route/manifest/intent by scope. Do not expose credentials, raw provider payload or filenames.
- Require two separately pinned ES256 public keys and distinct issuer identities. Verify exact issuer, audience, key ID, purpose, challenge, unique assertion IDs, bounded token lengths and lifetime (at most five minutes), and independent underlying evidence digests. Terminal assertion must attest no future or continuing execution across all relevant paths. Canonical assertion must attest exact read, write or cleanup step outcome. Cleanup step confirmation is not capacity release. Distinct keys/issuer strings are not proof of independently administered services.
- Certification reads actual owner-scoped admission/journal, registry, execution ledger and dispatch gate; requires exact lease, aligned journal, closed matching gate, frozen all-acknowledged call ledger and exact persisted digest. Check anchored witness and state before and after independent evidence retrieval. Return only the exact ledger recovery observation. No unknown/outstanding call certification through this adapter.
- Settlement checks exact command/lease/phase, same sealed successor (only proof/clock/revision may change), identical gate and calls. Re-fetch the same signed evidence and verify it again, reject expiry, revocation/changed receipts and state drift. One settlement attempt per owned invocation. Owner and external barrier must remain held through durable release; do not treat a successful verifier call as a durable release receipt.
- Evidence pair held only in invocation memory; proof digest retained by ledger/archive. No restart recovery, signature archive or persistent evidence registry supplied. Independent evidence source must retain actual observations and signatures and deny revoked evidence. Failure or expiry blocks release. This conservative implementation does not recover interrupted ownership or prove terminal outcomes for unknown calls.
- Actual independent issuers, trustworthy provider cessation and canonical state read-only evidence sources are not implemented/provisioned here. In particular a closed gate, HTTP success, abort, provider listing or matching digest cannot alone prove that accepted remote work cannot finish later. If the existing providers cannot establish that guarantee, keep the affected capability disabled. No new provider or paid infrastructure chosen.

## Architecture

```mermaid
flowchart TD
 L[Frozen exact execution ledger] --> Q[Bound evidence challenge]
 G[Permanent closed gate] --> Q
 A[Anchored admission and scope] --> Q
 Q --> T[Independent terminal execution issuer]
 Q --> C[Independent canonical outcome issuer]
 T --> V[Two signature and scope checks]
 C --> V
 V --> S[Ledger certification]
 S --> R[Revalidate same evidence and sealed state]
 R --> D[Independent durable admission settlement]
```

## Cause and solution

A recorded acknowledgment is not terminal provider proof. Use exact scoped challenge and two independently authenticated assertions, then revalidate against actual anchored state for certification and settlement. Cryptographic validation authenticates an issuer, not the physical claim; leave provider evidence acquisition as a hard prerequisite.

## Implementation sequence

1. Add challenge and independent signed evidence contracts (this increment).
2. Bind certification and settlement to anchored actual state (this increment).
3. Compose owner-scoped runtime, registry, authority, broker, transport and verifiers, keeping missing trusted backing fail-closed.
4. Establish real independent evidence issuers, rollback-protected backing, evidence retention and explicit interrupted-state recovery. No production activation without enforceable guarantees.
5. Finish product in existing production target, then deferred testing and bug fixes. Preserve existing UI design, hidden filenames and user manual unless workflow changes.

Untested source. No new infrastructure, credentials, migrations, live provider operations, feature activation or deployment. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
