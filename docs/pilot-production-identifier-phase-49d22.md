# Phase 49D.22 — verified production identifier correction

## Evidence (December 15, 2026)
Reviewed code e2a5385b3c09e4c2db115a5130e1ec2c034a6cd9. [Backend CI](https://github.com/georgekarlr/talaworks-backend/actions/runs/49564162596) and [Workers compatibility](https://github.com/georgekarlr/talaworks-backend/actions/runs/49564162362) both succeeded, including the non-superuser owner handoff regression. Refreshed production read-only baseline: 75 migration entries, previously corrected removal body, four original identifier fingerprints and validated CHECKs, all five reviewed function grant boundaries, exact 23 false gates, zero affected ledger counts, 50 private RLS tables and zero direct table/column boundary violations. Confirmed the production administrator is not a superuser, cleanup owner is restricted, platform-granted ADMIN-only membership remains non-inheriting and SET=false, schema owner is postgres and cleanup owner has USAGE but not CREATE.

User approved continuation of the two guarded schema corrections and the revised temporary owner handoff. Rendered the exact reviewed identifier generator from committed source and its original candidate, retaining eight original fingerprint guards, four CHECK replacements, four function replacements and restricted-owner metadata/permission restoration assertions. Used migration runner's transaction envelope and reviewed SET LOCAL timeouts, not an explicit nested transaction. Submitted one migration, **20261215150547 talaworks_49d22_guarded_identifier_correction**. Supabase reported success. No retries.

## Independent postflight
| Check | Observed |
|---|---|
| History | 76 entries; latest removal 20261215142709 and identifier 20261215150547 |
| Corrected exact function bodies | 5/5 (all original removal and identifier correction targets) |
| Non-body pg_proc metadata | All five digests identical to immediate preflight |
| Recovery function owner | Existing restricted owner preserved |
| Role membership and schema catalog | Exact pre/post digest equality; no SET or CREATE remains |
| CHECK definitions | Four validated replacements with explicit length 1–512 and ASCII exclusion predicates; multipart finished-generation state/equality checks retained |
| Feature gates | Exact 23-name inventory, single gate row, all false |
| Private tables | 50, zero RLS/table/column browser boundary violations |
| Affected ledger counts | Attempts, dispatches, legacy multipart, removals, incomplete recovery, enforced quota and applicant reservations all zero |
| Security advisors | Unchanged: 34 informational no-policy findings, two warning entries for one event-trigger helper, one leaked-password warning |

## Cause, decisions, before/after
The original identifier migration failed under production's nonsuperuser administrator because recovery_observe_v2 belonged to a restricted owner. That failed transaction rolled back, retaining 75 migrations. The reviewed temporary non-inheriting owner transition, based on historical 13D10K, now successfully replaced the body while restoring the complete original permission boundary before commit. All other function metadata and historical sources preserved.

| Before | After |
|---|---|
| Historical bounded regex repetition | Equivalent explicit length and ASCII validation |
| Restricted recovery owner conflict | Transaction-scoped owner transition with exact restoration |
| 75 production migrations | 76 |
| Closed feature gates | All remain closed |
| UI, application logic and manual | Unchanged |

```mermaid
flowchart LR
 A[Fresh original identifier baseline] --> B[Guarded transaction]
 B --> C[Restricted-owner replacement]
 C --> D[Restore permissions]
 D --> E[Remaining body and CHECK replacements]
 E --> F[Independent postflight]
 F --> G[Separate pilot acceptance]
```

## Next steps and limitations
1. Record this verified correction; no further DDL in this increment.
2. Review remaining event-trigger EXECUTE warning and leaked-password protection independently; no automatic settings or grant changes.
3. Prepare separately authorized hosted two-account acceptance with actual session, tenant and revision/receipt checks. Keep file, provider and billing gates closed until their own acceptance. Catalog and disposable evidence do not establish actual provider behavior or complete hosted authorization.
4. Verify recovery/maintenance arrangements and obtain explicit activation/deployment approval separately.

No customer records read or changed by the correction, business RPC invoked, provider file operation, deployment or gate activation. Recovery capability remains unverified. No project reference, credentials or provider IDs in this document. Existing app UI and user manual unchanged; documentation-only commit.