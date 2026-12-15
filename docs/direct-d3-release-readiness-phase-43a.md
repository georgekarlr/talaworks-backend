# D3 Phase 43A — canonical signed witness evidence archive

## Verified baseline
Phase 42B commit ed820a88bedc7661feb95daeb9942ddf54bfdc49; CI 49388440134 passed 572/572 tests per supported Node version and six of six PostgreSQL persistence rehearsals, including restricted witness child-process verification.

## Goals / decisions
Retain exact canonical witness record bytes and digest atomically in the existing pin database, separate from publication database. Recheck historical signature and signed transition continuity against a separately supplied expected final pin, without original witness bundle or signer. No new authority, runtime registration, production migration, external network or deployment.

## Cause and before / after
A digest alone cannot recover signed contents. Retain bounded canonical bytes in immutable history, with SQL byte/digest equality. Refactor the existing signature verifier into reusable authentication and freshness-aware advancement. Historical review checks each signature, exact canonical encoding, ordered prior/next checkpoint and inventory linkage, winning proposal, signed materialization continuity and expected final pin. It never returns fresh authorization. This reviews witness statements, not a complete archived publication/provider replay.

## Architecture
```mermaid
flowchart LR
 W[Public signed witness record] --> V[Existing authenticated advancement]
 V --> C[Atomic paired CAS and exact bytes]
 C --> H[(Independent pin history)]
 H --> R[Historical signature and chain review]
 P[Separately supplied expected final pin] --> R
 R --> S[Historical reference only; no freshness]
```

## Implementation
1. Extract reusable signature authentication without weakening live time-window checks; expose exact canonical record bytes and unchanged digest.
2. Add bounded archive decoder and historical chain review against independently supplied final checkpoint/inventory pin and witness public key. Require every revision in order and exact row correspondence.
3. Add bytea to disposable pin history, SHA-256 equality constraint, and atomic retention in existing CAS. Reject mismatched bytes and immutable updates.
4. Read canonical records after controlled restart, remove original witness bundle and recover from retained pin history. Retain existing stale, rollback and race checks.
5. Add four Node regressions and run exact commit CI.

## UI and manual
Adopt existing composable architecture. No new UI, filename display, user-facing logic or manual update.

## Limits and next
The archive is external to the publication database, not an independently administered external service. Both databases share the disposable host/owner. A final pin obtained from the same rolled-back source cannot detect rollback. Historical authentication does not prove when a statement was actually signed, freshness, completeness of real provider events, full historical publication replay or recovery of live authority. SQL checks byte/digest consistency, not Ed25519 authenticity; privileged bypass remains possible. Next: externally retained full publication evidence and independently anchored recovery, with operational custody, restore and trusted-clock requirements. Release remains NO-GO.
