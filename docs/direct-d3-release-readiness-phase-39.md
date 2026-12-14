# D3 release readiness — phase 39: materialized snapshot provenance rehearsal

## Verified baseline
Phase 38B commit c9d88d83967e406c86019df3667c4cabe9b94183; [CI run 49379290905](https://github.com/georgekarlr/talaworks-backend/actions/runs/49379290905) passed 552/552 tests on each Node version and all six disposable PostgreSQL suites, including separate pin-database CAS and restart. Phase 39 requires its own verification.

## Goals and decisions
Materialize the exact existing joined-publication-snapshot-v1 digest preimage without changing digest format. Bind immutable bytes to the existing snapshot generation in the signed fixture. Reconstruct trust advancement from actual persisted snapshot and signed record bytes, independent pin and synthetic trusted clock; remove candidate input files before pin replay. No new production authority, migrations, runtime registration, storage provider calls, secrets or deployment.

## Cause and before / after
| Before | After |
|---|---|
| Generation stored digest and counts only | Exact bounded canonical bytes with SQL SHA-256 constraint |
| Pin review consumed separately retained candidate fixture | Pin review reconstructs registry, prior/current joined snapshots and signed history from persisted readback |
| Prior snapshot supplied by caller | Prior materialization checked against signed predecessor and exact registry prefix |
| Stored digest alone | Strict canonical encoding and full existing signed joined replay |

## Architecture
```mermaid
flowchart LR
 A[Synthetic joined snapshot] --> B[Canonical bytes and digest]
 B --> C[(Immutable generation row)]
 C --> R[Post-restart exact readback]
 D[(Signed record and attempt)] --> R
 P[(Separate trusted pin DB)] --> V[Full signed historical replay]
 R --> V
 V --> K[Expected and next pin references]
 K --> P
```

## Specific logic and implementation
1. Extract canonical preimage helper and retain existing digest semantics. Validate bounded bytes, canonical JSON, domain, stream, arrays and hash before decoding materializations into frozen ordinary data.
2. Compose existing trust-pin review with materialized current and predecessor snapshots. Require exact predecessor registry prefix, correct predecessor presence, signed history and exact proposal/receipt. No raw digest-only advancement.
3. Extend disposable signed snapshot table with non-null immutable bytea, eight MiB bound and SQL SHA-256 check. Register atomically under existing anchor/head lock. Test malformed digest binding, stale registration, update and deletion denial.
4. Read both actual generation rows and signed records after controlled restart. Delete original fixture candidate files. Use independently read pin and actual lookup evidence to advance revision 1 and 2; preserve skip, unknown competitor, rollback and concurrent CAS tests.
5. Add four Node regression tests and run exact commit CI. No execution evidence until green.

## UI and user manual
No customer-facing behavior, filename display, new UI design or manual change. Adapt existing architecture only. All production gates remain inactive; release NO-GO.

## Limitations and next steps
SQL binds bytes to digest but does not validate canonical JSON, signatures or underlying provider facts; those reference checks are performed in TypeScript. Synthetic fixture is the materialization source; this does not establish independent database snapshot acquisition, complete inventory, authenticated provenance, external trust custody or rollback resistance. The predecessor materialization digest is not separately independently pinned. Current proposal binds exact materialization; the signed manifest binds reviewed projections, not a general attestation of all underlying bytes. Same cluster and privileged owner remain fixture limitations. Next: independently materialized inventory provenance, append-only publication attempt retention and authenticated operational boundaries. No production readiness claim.
