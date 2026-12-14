# D3 Phase 41 — independent inventory anchoring rehearsal

## Goals and decisions
Compose existing materialized signed checkpoint verification and Phase 40 inventory replay. Advance checkpoint and inventory pin references together in the separate disposable pin database. Use an independently constructed synthetic expected event commitment, not a digest from publication readback. No live infrastructure, routes, credentials, production migration or feature activation.

## Cause / before and after
Phase 40 checks a one-off inventory commitment; a later read could omit previously observed attempts if it were allowed to supply its own new commitment. Preserve the independently held prior count/head and verify exact prefix continuity. Require the final inventory commit to match the signed checkpoint and exact winning proposal. Persist both commitments in the same immutable history row and CAS transaction. This protocol requires a commit at the end of each anchored prefix; it is not a general independent event ingestion service.

## Architecture
```mermaid
flowchart LR
 P[Prior independent checkpoint and inventory pin] --> V[Composed signed and inventory replay]
 R[Persisted canonical snapshots, records and inventory] --> V
 E[Independently expected next inventory commitment] --> V
 V --> C[One atomic CAS]
 C --> H[(Immutable paired pin history)]
```

## Implementation
1. Reuse the pure materialized review and inventory replay, compare previous pinned prefix count/head and revision, require last committed digest and exact proposal binding.
2. Capture actual first and second inventory snapshots in the existing disposable runner. Derive expected commitments from the separate known submission plan. No database-supplied expected digest.
3. Extend independent pin history to hold inventory count/head; genesis is stream-derived. Under existing head lock compare both prior commitments, validate monotonic count, insert the paired history and advance head atomically.
4. Exercise skipped genesis, retained unknown, stale inventory pin, invalid count, injected fault, rollback, concurrent CAS, immutable history and restart. Add four Node tests for composed advancement, stale prefix, omission, mismatched winning proposal.
5. Verify exact commit CI and retain the corrected Phase 40 run separately.

## UI and manual
No user-facing change; adapt existing composable architecture and preserve UI, filename restriction and manual.

## Limits and next
Independent expected commitment is still synthetic, not an authenticated live source. Same PostgreSQL cluster/owner; SQL does not verify external evidence or signature, and privileged bypass remains possible. No independent operational authority, key custody or restore resistance. No release approval. Next: authenticated operational trust boundary and externally retained commitment provenance.
