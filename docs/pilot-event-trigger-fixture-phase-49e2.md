# Phase 49E.2 — event-trigger fixture repair (review only)

## Evidence
At 4fcc06b83e5892491ba3e30b52d7fa29d1becb1a, [Backend CI](https://github.com/georgekarlr/talaworks-backend/actions/runs/49572088584) failed only the disposable core pilot SQL job. Both Node jobs, billing admission and [Workers compatibility](https://github.com/georgekarlr/talaworks-backend/actions/runs/49572088735) passed. Core SQL logs show every preceding storage lifecycle, preflight, removal, identifier and restricted-owner check passed; new event-trigger fixture stopped at line 14: role "postgres" does not exist. No candidate migration was run on production.

## Specific cause and solution
The disposable cluster is initialized with `initdb -U fixture`; earlier temporary postgres roles were rolled back. The new independent fixture assumed that name existed. Explicitly create it when absent, solely in the rollback-only private cluster, add the required private schema usage, create the event trigger as a temporary superuser and then demote to a nonsuperuser before running the unchanged exact production candidate. Test the three DDL forms as an ordinary creator for whose tables the helper has inherited owner rights (fixture-only membership). This tests the permission correction in a closer administrative context; it does not prove automatic RLS for tables whose owners the actual helper cannot administer.

| Before | After |
|---|---|
| Assumed postgres role exists | Explicit disposable role setup |
| Superuser during ACL correction | Nonsuperuser migration owner |
| Implicit helper rights over creator tables | Explicit fixture-only owner-rights model |
| Production candidate | Byte-for-byte unchanged |

```mermaid
flowchart LR
 A[Private fixture setup] --> B[Create observed event trigger]
 B --> C[Demote administrator]
 C --> D[Exact reviewed revoke]
 D --> E[Three DDL forms and RLS checks]
 E --> F[Rollback]
```

## Steps
1. Fix only fixture and document the precise failure; do not relax the original function fingerprint or ACL guards.
2. Re-run exact-commit CI; verify the RLS regression and existing authorization jobs. CI pending.
3. Refresh hosted read-only catalog, history and advisor baseline, then request separate authorization for the narrow revoke. No production grant changes in this increment.
4. Review leaked-password entitlement and hosted pilot acceptance separately.

Existing UI, filename policy, architecture and user manual unchanged. No production reads or changes in this increment; last verified history=76, all 23 gates closed. No application deployment, auth configuration or provider operations. Recovery capability and full hosted acceptance remain unverified.