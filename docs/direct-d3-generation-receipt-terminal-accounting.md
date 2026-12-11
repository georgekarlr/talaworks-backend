# Shared provider identity, receipt replay and terminal admission

## Goal / decision
Consolidate symmetric D2/D3 provider identifier uniqueness, exact publication receipt replay and terminal D3 admission accounting. Source-only, with every existing hard-off constraint and D3 insert denial retained. Reuse the current destination namespace; no provider I/O, release of physical reservation charge, credential, grant or live migration.

## Cause / before and after
The previous D3 observation compared against existing D2 identifiers, but a future D2 observation could collide with D3. The new common primary key covers both directions, including D2 multipart sessions and finished generations. Exact same-attempt reuse of a multipart session as its generation is allowed; all other ownership collisions deny atomically. The previous D3 budget counted even successfully published attempts forever; a publication plus zero remaining completion reserve now ends its held-attempt charge. The private receipt read returns the original result without re-running publication.

## Architecture
```mermaid
flowchart LR
 D[D2 session / generation] --> G[Immutable shared generation identity]
 W[D3 positive observation] --> G
 W --> P[Immutable publication]
 P --> R[Exact authorized receipt replay]
 P --> B[Terminal admission accounting]
 H[Settled completion hold] --> B
 G --> M[Existing logical byte meter]
```

## General and specific logic
- Require exact inactive 65-table pre-state, empty D3 ledger/holds, owner/RLS and both hard-off constraints. Transaction backfills existing D2 identifiers, collapses same-attempt duplicates only and aborts on cross-attempt collisions. AFTER triggers register newly assigned D2 values and D3 observed generations. Primary-key conflict handling accepts only identical owner; no history change or reuse after cleanup. Uses fixed postgres-owned trigger context and no new caller grants. Destination namespace matches existing destination-scoped uniqueness, not a claim of provider-global uniqueness across unrelated destinations.
- New registry is metered via destination organization attribution using the existing logical byte meter; target 66 tables, 53 metered, five reserve tables. Registry growth is an actual logical charge; the existing provisional transfer reserve does not yet consume registry row charges, so sizing must be revisited before hard enforcement.
- Shared budget excludes D3 attempts only when a durable publication exists and the corresponding completion hold has zero remaining bytes. Unobserved, uncertain, observed-only, expired and inconsistent attempts remain held. Physical destination reservation charges and original D2 rules are unchanged. No cleanup or provider absence inference.
- Separate receipt lookup requires the signed-user transaction context, original actor/session, exact original request (including prepublication revisions), exact destination binding, immutable publication, settled reserve and registered generation. Recheck current applicant access, active editable visit, exact resulting revisions and field visibility. Permit expired original reservation for receipt lookup only, never for mutation. Later edits or changed access deny; not a general historical attachment listing. No additional revision increments, publication mutation or automatic retry.
- No new signed operation is registered. Future wrapper must bind the exact receipt operation and payload; generic proof context is not sufficient alone. Current hard-off gate prevents successful receipt reads. Existing SQL publication bodies are unchanged.

## Implementation sequence
1. Review the D2 session/generation and D3 observation/publication definitions.
2. Add closed shared identity registry, backfill and symmetric insert triggers; extend logical metering.
3. Reconcile held-budget terminal predicate and add closed read-only exact receipt projection.
4. Align operation-specific signed wrapper and TS receipt contract, actual provider provenance, accounting reserve sizing and generation trigger lock ordering; then address sealed-version binding, form attachment visibility and multipart/recovery.
5. Complete remaining product implementation before consolidated tests and fixes.

## UI and limitations
Existing UI and manual unchanged; no filename display. No tests, CI, build, migration, database access, grants, provider operation or deployment initiated. The proposed registry backfill, concurrency/trigger ordering, ACLs, SQL compatibility and receipt replay behavior are unverified. The registry is destination-scoped; physical binding aliases require separate review. Existing hard-off constraints remain; no end-to-end D3 transfer or release is claimed.
