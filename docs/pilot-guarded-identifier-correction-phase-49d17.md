# Phase 49D.17 — guarded identifier correction (review only)

## Baseline and goal
Backend 8b2ed12e2148936b64e31189b4f733d4f3c4bce3, [Backend CI 49560661734](https://github.com/georgekarlr/talaworks-backend/actions/runs/49560661734) and [Workers 49560661675](https://github.com/georgekarlr/talaworks-backend/actions/runs/49560661675) passed. 49D.8 already rehearsed corrected length/ASCII predicates and 49D.9–14 covered multipart, observation, publication, recovery and output behavior. The remaining gap is transaction-level migration admission and postcondition review, not a new product route.

## Decisions and before/after
Generate from the existing reviewed correction, preserve all eight original catalog guards and eight actual replacement statements, require exact inventory, closed singleton gate state, administrator context, locks, validated original constraints and reviewed function boundary metadata. Preserve full pg_proc metadata except prosrc, confirm corrected source and validated constraint form, and verify gates unchanged. Do not replace observed hosted fingerprints with fixture-local hashes. No execution or automatic migration.

| Before | After |
|---|---|
| Candidate with original fingerprint checks | Same exact guards plus boundary and postcondition checks |
| Standalone SQL | Reproducible review generator |
| Behavioral compatibility tests | Additional open-gate and drift denial tests |

```mermaid
flowchart LR
 A[Reviewed 49D.8 source] --> B[Exact inventory and guard extraction]
 B --> C[Closed gates and original baseline]
 C --> D[Transactional replacements]
 D --> E[Function metadata and CHECK verification]
 E --> F[Separate review]
```

## Implementation
1. Generate review SQL with `python3 scripts/generate-identifier-correction.py`. Original historical candidate remains unchanged.
2. Integrate rollback-only fixture denial tests for open gates and drift, preserving gate and function snapshots. Existing legacy evidence and canonical behavior tests remain intact.
3. Run exact-commit CI. The positive guarded path still requires an authorized target matching original hosted fingerprints; fixture denial tests do not establish successful execution of the full guarded migration.
4. Refresh read-only hosted history, advisors, project, exact grant/gate inventory, and candidate baseline. Separately review maintenance window, dependencies, unresolved work and authorization before any migration.

## UI and limitations
Existing design, user manual and filename policy unchanged. No provider work, deployment, grant/gate change or hosted migration. Current hosted state was not re-read in this increment; previous connector errors remain unresolved. Postconditions are defense in depth, not full-schema/ACL proof. CI pending.