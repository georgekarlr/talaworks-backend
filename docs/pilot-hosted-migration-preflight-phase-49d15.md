# Phase 49D.15 — read-only hosted migration preflight

## Verified baseline
Backend 1017a93ac9dcc55c578bcd166b34013cfa55059f: [Backend CI 49557487495](https://github.com/georgekarlr/talaworks-backend/actions/runs/49557487495) all four jobs passed, and [Workers 49557487475](https://github.com/georgekarlr/talaworks-backend/actions/runs/49557487475) passed. Disposable sequence now includes single/multipart output publication, atomic approval/release, actual redacted list, outsider denial, immutable released rows, and independent quota. No full hosted migration replay or live provider journey.

## Cause and decisions
Two prospective corrections remain: 49D.8 identifier CHECK/function compatibility and 49D.11 removal replay alias disambiguation. Original migration files are preserved. Supabase project discovery returned an internal connector error twice; no current hosted project, migration count, catalog, gate state or advisor status could be established this turn. Earlier observations are historical only. Rather than guessing or applying DDL, generate one catalog/feature-gate SELECT from the reviewed sources. Default wraps it in a read-only transaction with statement timeout; query-only mode is for read-only connectors. No connection, credentials, provider IDs, customer data, or SQL mutation. No grant change.

| Before | After |
|---|---|
| Separate historical baseline checks | Repeatable source-derived preflight |
| Manual removal function comparison | Original/corrected body fingerprints |
| Uncertain current hosted state | Explicit unverified blocker; fail closed |
| No automatic cross-check in pilot | CI assertion for already-corrected disposable bodies |

## Architecture
```mermaid
flowchart LR
 A[Historical source] --> X[Source-derived preflight]
 B[Two reviewed corrections] --> X
 X --> C[Read-only catalog and gate SELECT]
 X --> D[Disposable CI assertion]
 C --> E[Original baseline or drift]
 D --> E
 E --> F[Separate authorized migration review]
```

## Implementation and acceptance
1. Generate the four original identifier definition fingerprints and four CHECK definitions from the existing candidate guards; compare removal body against historical and reviewed definitions. Classify absent, overloaded, signature mismatch, original, corrected body or unreviewed. Check owner, invoker/definer, search path, ordinary browser execute, PUBLIC and removal owner-only ACL. Constraint drift is never assumed corrected.
2. Require one singleton, at least one enabled-suffix gate, all such gates closed, administrator context and all original baselines before reporting original-baseline readiness for review. This is not a complete ACL, schema, gate inventory or migration readiness proof. No automatic apply even when ready.
3. Run the generated assertion after 49D.14 in disposable CI: three corrected bodies, two deliberately absent legacy definitions (their rehearsal was rolled back to a savepoint), four constraint checks, open gates and no original-baseline readiness. CI pending.
4. Once authorized hosted read access works, resolve exact project, run current migration history, advisor and catalog preflight, compare intended role ACLs and full gate inventory, verify current no-go state and any drift. If any baseline is absent, corrected or unknown, stop and reconcile. Check storage and quota consistency using scoped aggregate queries only if explicitly authorized. Prepare separately authorized reviewed migration transaction with in-transaction lock/baseline guards, post-apply body/constraint/ACL and gate checks. Never use the fixture on hosted DB.
5. Keep hosted two-account journey, actual provider operation, Auth/advisor remediation, operational gate decisions, full migration replay and production activation separate.

## UI and manual
No user-visible logic, design, filename display, manual or production change. No live migration, deployment, feature activation or provider operation. The new preflight is a narrow baseline assessment, not a security certification. Previous hosted catalog observations must be refreshed.