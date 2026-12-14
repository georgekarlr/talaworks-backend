# D3 release readiness — phase 38A: independent trust-pin advancement review

## Verified baseline
Phase 37 commit 365d35401f5282ebf0ab939536e5bceafff00437; [CI run 49375117940](https://github.com/georgekarlr/talaworks-backend/actions/runs/49375117940) completed successfully on both Node jobs and the disposable PostgreSQL 16 job (six rehearsals). Phase 38A changes require separate verification.

## Goals and decisions
Implement a pure, inactive single-step trust-pin advancement review before designing a separate durable pin store. Reuse the existing complete joined historical review, canonical publication envelope and exact recovery reference. The pin comes from a separately supplied trusted source; the publication candidate cannot override it. No database adapter, credential, issuer, publication authority, live migration or gate change. This is a preparation increment, not durable trust.

## Specific cause and before / after
| Concern | Before | After |
|---|---|---|
| Trust pin | Manually supplied predecessor for each candidate | Explicit expected and next immutable pin references |
| Readback | Publication review and recovery separately | Exact proposal, signed record and committed evidence reference required together |
| Failure | Unresolved attempt could be mishandled by a future caller | Unknown/mismatched evidence cannot yield a next pin |
| Concurrency | No independent pin CAS | Single-step CAS input prepared; actual CAS remains unimplemented |

## Architecture
```mermaid
flowchart LR
 P[Independent expected pin] --> V[Full joined signed review]
 S[Candidate history and snapshots] --> V
 V --> E[Exact publication envelope]
 R[Supplied readback references] --> C[Compare exact bytes and recovery]
 E --> C
 C --> N[Expected and next pin references]
 N -. future .-> D[Separate durable CAS]
```

## General and specific logic
1. Accept expected trust pin independently from candidate, snapshot decoded ordinary inputs and reject unexpected keys.
2. Reuse full signed historical review, including immutable predecessor and registry/chronology coverage; candidate must be the next revision.
3. Compare exact canonical proposal and signed record, and attempt-specific committed evidence digest; reuse recovery projection and reject conflicts.
4. Return immutable expected and next pins retaining stream, issuer and public key, incrementing revision by exactly one. The caller must perform actual independent CAS. Failure produces no advance reference.
5. Test genesis-to-successor, stale/skip/replay, unknown or competing evidence, byte changes, trust injection, getter rejection and wrong key. Run existing automatic CI before claiming verification.

## UI and manual
No application UI change; retain existing slate/accent design and no visible filenames. No user manual change because no behavior is exposed. No new runtime imports, routes, provider calls or production gates.

## Limitations and subsequent steps
Matching supplied bytes/evidence can be fabricated by a caller and cannot prove that an attempt committed. Require authorized readback and independently persisted pin, atomic compare-and-swap with authenticated source, restart/rollback/replay tests and materialized snapshot provenance. Separate trusted time and authority remain required. Do not activate any D3 functionality. Release NO-GO.
