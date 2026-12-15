# Phase 49D.18 — refreshed read-only hosted correction readiness

## Verified baseline and observations
Backend 781da6f014eb14deb1d2e85e4210c4768c87ba39: [Backend CI](https://github.com/georgekarlr/talaworks-backend/actions/runs/49561439199) and [Workers compatibility](https://github.com/georgekarlr/talaworks-backend/actions/runs/49561439564) succeeded. Restored connected read-only project discovery; matched target to private frontend implementation plan without committing its project reference. December 15, 2026 read-only migration inventory, security advisor and source-derived catalog SELECTs completed. No business RPC, user records, provider data, live mutations or secret material.

| Check | Result |
|---|---|
| Migration history | 74 entries; latest 13D21C closed payment recovery ingress |
| Intake gate | Single row, all 23 enabled-suffix gates false |
| Private tables | 50; all RLS enabled |
| Effective direct browser table grants | 0 (table-level privileges; column-level recheck is separate) |
| Original function baselines | 5/5, one definition each, exact signatures and original bodies/definition fingerprints |
| Original validated CHECK baselines | 4/4 |
| Browser EXECUTE on correction targets | 0 |
| Spent/unknown removal jobs and dispatches | 0 each |
| Corrections applied | 0 |

All five targets have reviewed owner, volatility, security mode and empty search path. Actual EXECUTE ACLs match the narrow intended boundaries: owner only for legacy multipart, removal and recovery routines; canonical observation also permits the existing internal owner role. Neither corrected body is installed (all five corrected body comparisons false). These observations are point-in-time catalog evidence, not approval for DDL or proof of absence of active external work.

## Security advisor
34 private RLS/no-policy informational findings; do not create permissive policies just to silence them. Two warning entries concern the same public event-trigger helper, confirmed to return event_trigger with one bound trigger and both ordinary roles holding EXECUTE. This is not evidence of a normal callable business RPC. Review narrow grant remediation independently. One leaked-password protection warning remains. References: [RLS information](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy), [anonymous definer](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable), [authenticated definer](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable), [password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection).

## Cause, decisions and implementation
The connector failure previously prevented original-baseline confirmation. Now that the live inspection succeeded, tighten the reusable preflight to require exact observed gate-name inventory, false boolean gate values, exact empty search path, owner-only or owner-plus-canonical-internal EXECUTE inventory without grant option, and no spent/unknown dispatch/removal. This is deliberately more conservative than the historical preflight. No new runtime feature or grant. CI for this refinement pending.

```mermaid
flowchart LR
 A[Reviewed correction sources] --> B[Read-only baseline and ACL check]
 C[Live catalog and gate inventory] --> B
 B --> D[Point-in-time matched original baseline]
 D --> E[Explicit migration authorization and maintenance review]
 E --> F[Guarded correction and postflight]
 F --> G[Separately authorized hosted pilot]
```

1. Verify exact review branch CI and identify the designated target from private plan (done).
2. Read current history, gates, constraints, definition bodies, ownership and effective table privileges, advisor findings and unresolved counts (done).
3. Commit reproducible tighter preflight plus redacted observations (this increment). Re-run CI and repeat current hosted checks immediately before an authorized change. Do not substitute fixture hashes.
4. Review migration sequence and maintenance/recovery plan; separately authorize and apply only exact reviewed correction SQL, one transaction at a time with locked baseline/postcondition checks. Recheck bodies, constraints, ACLs, gates and ledger counts between transactions. Stop on drift. No automatic application.
5. Resolve Auth and event-trigger advisor review; obtain separate authorization for actual two-account hosted pilot, provider and billing acceptance. Keep launch gates closed.

## UI and limitations
No user-facing behavior, UI design, filenames, manual, historical migration, operational setting or production data changed. This is not complete hosted migration replay, verified recovery capability, proof of end-to-end isolation or actual provider acceptance. The positive identifier migration path has not been executed; only its previous disposable denials/behavior and live original baseline are verified. Explicit change authorization remains required.