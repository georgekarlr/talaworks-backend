# Phase 49D.20 — production removal correction and identifier review hold

## Production execution evidence (December 15, 2026)
User authorized only the two reviewed schema corrections, with all gates closed and no deployment, Auth or unrelated permission changes. At review head ac8fb8549d88b3e971f7382807b249b536f4c88f, prior backend and Workers CI passed. Fresh source-derived preflight: five original bodies and grant boundaries, four CHECK baselines, exact 23 closed gates, 74 history entries, zero affected ledger counts, 50 private RLS tables and zero direct table/column grants. Rendered exact reviewed removal guarded DO block and SET LOCAL timeouts, using the migration runner envelope instead of explicit nested BEGIN/COMMIT. Alias-only source comparison passed.

Supabase returned success for **20261215142709 talaworks_49d20_guarded_removal_replay_correction**. Independent postflight: 75 history entries, corrected removal body, all five expected permission boundaries, four other original bodies and constraints, exact 23 gates still false, zero affected ledger counts and zero private RLS/table/column boundary violations. The transaction guard checks full non-body pg_proc metadata equality and unchanged gate state. Advisors unchanged: 34 informational RLS/no-policy; two warnings for one event-trigger helper; one leaked-password warning. No business invocation, object deletion, customer-data change, provider activity, deployment or gate/permission change.

## Second migration held before execution
The identifier generator declares pg_proc row variable p, while historical fingerprint predicates use SQL alias p. This is a potential PL/pgSQL name-resolution ambiguity on the previously unexecuted positive path. Denial tests stop before those predicates. No second migration request submitted. Rename only local row variable to function_row, retain original guards, fingerprints, replacements and metadata comparisons, and add a disposable positive catalog alias-resolution probe. CI pending. Full positive guarded identifier migration remains unverified.

| Before | After |
|---|---|
| 74 history entries | 75; removal body corrected |
| Identifier guard variable p | Distinct function_row |
| Historical predicate aliases p | Unchanged |
| 23 closed gates | Unchanged |

```mermaid
flowchart LR
 A[Fresh baseline] --> B[Removal migration applied]
 B --> C[Independent postflight passed]
 C --> D[Identifier source review hold]
 D --> E[Correct variable and run CI]
 E --> F[Fresh preflight and reviewed identifier migration]
```

## Implementation and next checks
1. Record verified production removal and unchanged boundary (done).
2. Preserve historical fingerprint predicates, isolate local guard variable and add positive alias-resolution probe (this commit).
3. Run exact-commit CI; do not infer full positive migration execution from denial/probe results. Recheck identifier original baseline, corrected removal body, history=75, gates and empty ledgers. Review revised transaction before submitting only authorized identifier correction. Stop on error; no automatic retries or rollback migration.
4. After successful identifier migration verify history=76, five corrected bodies, four exact validated CHECKs, preserved metadata/ACLs, unchanged gates, private boundary and ledger counts. Keep activation and advisor remediation separately authorized.

## UI and limitations
Existing UI, filename policy, composable architecture and user manual unchanged. Production removal schema correction only; no identifier migration, deployment or activation. Recovery capability remains unverified. Source-level ambiguity risk is not a reported production error; regression verification pending.