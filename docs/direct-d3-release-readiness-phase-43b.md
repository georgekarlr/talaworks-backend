# D3 Phase 43B — full historical publication evidence recovery

## Verified baseline
Phase 43A a1090f1833e06fb729882b3e96940c511bf9eb91, run 49462558774: both Node matrices 576/576, all six PostgreSQL rehearsals passed, including canonical witness archive recovery.

## Goal and decisions
Retain materialized canonical snapshots, exact submitted proposal and signed record payloads (including unresolved competitor), inventory projections and committed-reference/unknown outcomes in a separate disposable pin database. Compose historical witness chain and full publication replay against a separately retained final pin. No live authority or retry.

## Cause / before and after
Phase 43A retained signed witness statements but not their underlying publication contents. New bounded canonical archive envelopes retain public evidence per revision. Replay validates byte digest, exact canonical encoding, full inventory, all submitted attempt payloads, signed manifests and prior materialization via existing reference reviews. Historical replay uses an inferred point in the intersection of signed validity windows, not a trusted observed commit time. The bounded fixture assumes candidates for one revision share its materialization.

## Architecture
```mermaid
flowchart LR
 R[Publication readback] --> A[Canonical evidence staging]
 A --> S[(Immutable pin DB archive)]
 W[Authenticated witness review] --> C[Atomic pin CAS]
 S --> C
 C --> H[History with archive digest FK]
 H --> V[Historical full replay]
 S --> V
 P[Separately retained final pin] --> V
 V --> X[Historical references only]
```

## Steps
1. Implement bounded canonical archive pack/decode and composable full historical replay.
2. Stage immutable public bytes using COPY rather than large SQL argument payloads. Bind generated SHA-256 archive digest via FK in atomic existing pin CAS. Staged rows can survive failed CAS and are not committed references.
3. Retain exact payloads for both committed attempts and unresolved competitor. Check attempt IDs, proposal and record digests, canonical bytes and exact outcomes against authenticated inventory; verify both signed manifests and historical witness statements.
4. Rehearse mutation denial, existing rollback/race/restart, delete temporary staging and inventory files and recover only committed archive rows. Add four unit tests for replay, omissions, tampering and noncanonical bytes.
5. Verify exact commit in CI.

## UI and manual
Existing composable design, no user-facing changes, filename exposure or manual update.

## Limits
Separate database, same disposable host/owner. Staging and CAS are separate transactions; only history link is atomic. SQL does not verify signatures, and staged rows are not operational authorization. Evidence is synthetic, shared snapshot per revision, bounded 12 MiB per envelope/64 MiB total, no trusted observed commit time, independent administrative custody, real provider completeness, restore resistance or activation. Next: independent restore/rollback verification and operational evidence custody. Release remains NO-GO.
