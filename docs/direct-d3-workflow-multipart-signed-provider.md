# Closed D3 multipart signed provider composition

## Goal and decisions
Reuse the existing B2 multipart adapter, fixed D3 proof domain, authoritative destination resolver and canonical work/publication projection. Keep existing reservation cap and all inactive guards. One request owns one operation; durable spend precedes a single provider mutation; no automatic retransmission. No live provider configuration or endpoint registration.

## Before / after
Previous multipart ledger had private operation bodies and work projection but no signed caller or composed provider adapter. Add seven exact signed operations (discover, claim, work, spend, observe, storedTarget, publish) to the D3 inventory (20 total), reuse the existing resolver independently of the single runtime, and add an injected request-owned multipart composition.

## Architecture
```mermaid
flowchart LR
 R[Authoritative reservation] --> W[Signed multipart work]
 W --> S[Durable spend]
 S --> B[One B2 start / part / finish]
 B --> O[Positive acknowledgment]
 O --> W
 W --> V[Exact full-object readback]
 V --> P[Signed canonical publication]
```

## General and specific logic
- Same proof key/nonce infrastructure and separate D3 HMAC domain; exact field inventories and multipart-only gate checks. D2 unchanged. No public grant. SQL payload includes exact sequence and nullable part hashes; private ledger derives geometry and action. Multipart publish accepts only >5,000,000 through 10,485,760 bytes. Existing reserve remains capped at 5,000,000.
- Authoritative resolver is extracted as a composable helper, existing single runtime still uses it. Trusted catalog derives descriptors from injected config; no fallback. Work binds actor/session, exact reservation, destination, geometry, positive acknowledgments and unresolved sequence.
- Begin discovers existing attempt before claim; only unspent start may dispatch. Part computes both hashes from owned bytes and exact geometry; an acknowledged identical part can return progress without another write. Unknown or conflicting operations deny. Finish requires all ordered confirmed intents; acknowledged finish returns progress without repeat write. Commit uses shared exact-generation verification and repeated private target lookup. Public results contain progress or minimal receipt, not provider IDs.
- Inner write lane limits one mutation after spend, checks exact object prefix/session/provider ID, part checksums and finish list, bounds metadata and rejects redirects. Existing adapter checks actual B2 response. Read-only commit exposes exact-generation reader; outer serving must bind provider transport and enforce download lane. No retry, cleanup, or recovery mutation. Existing SQL held capacity remains unchanged.
- No tables added: proposed 69 tables, 56 metered, five completion reserves. Existing single transfer path unchanged except extracted resolver.

## Implementation sequence
1. Extend fixed signer and private dispatcher, retain all gates and revoked wrapper.
2. Extract reusable destination selection and compose multipart runtime with shared B2 adapter and publication preparation.
3. Add bounded multipart HTTP routes, per-route proof/provider restrictions and progress/receipt projection. Align reserve/read ceilings only behind multipart gate and reconcile private transport call bounds and existing browser framing.
4. Complete verified recovery/removal, workflow admission/owner configuration and frontend integration, then consolidated testing and correction.

## UI and limitations
No user-visible behavior, manual or filename changes. No tests, CI, builds, DB migration, grants, credentials, live provider calls or deployment. All source unverified and unmounted. Current hard-off SQL and revoked wrapper prevent live multipart success. The existing provider HTTP and signer are injected trusted dependencies; outer worker transport, precise SQL type compatibility, provider configuration, reservation/read cap alignment and recovery remain unresolved. Begin/status progress still does not expose an explicit unresolved start/finish status to the browser; later HTTP contract must represent uncertainty without provider metadata. No operational completion claimed.
