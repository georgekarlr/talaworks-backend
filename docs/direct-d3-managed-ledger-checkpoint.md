# D3 managed canonical ledger installation checkpoint — 13D10H–L

## Verified input and scope
[Backend CI 49067016497](https://github.com/georgekarlr/talaworks-backend/actions/runs/49067016497) at 8cf1ab4bc96ce0588e38441c1d57865a5626f148 passed 494/494 Node tests on both supported Node runtimes, 59 Python harness tests, native PG17 role experiment, and independent 64/64 and 70/70 SQL source and execution checkpoints. The final settings bracket was revoked before step 65 and both scratch servers shut down. This establishes the inactive 13D10G foundation, not operational ledger behavior.

## Goal, cause and decision
Before: the fixed managed checkpoint stopped at G; H–L had only source-level review. After: add an opt-in fixed 75-step mode, preserving both smaller checkpoint modes. Run the original 64, B–G, then H operations, I publication, J legacy retirement, K retention/inspection, L lifecycle in that order under the same disposable non-superuser installer. Reuse the external transaction registry and composable append function. Do not accept arbitrary migration lists, modify historical SQL, seed storage, register accounts or broaden temporary grants. The 123-source inventory remains non-executable.

## General and specific logic
The shared preparation function validates all source bytes before opening a cluster, checks duplicates and exact pinned historical transaction boundaries, and enforces the cumulative byte budget. The existing permission brackets remain fixed at steps 29, 37, 64. New H–L steps run as postgres with one external transaction each. First failure stops execution, and scratch cleanup remains mandatory. Separate CLI modes are mutually exclusive. Native installation assertions are not proof of live hosted parity, real dispatch, quota consistency or fencing.

```mermaid
flowchart LR
 A[64 fixed sources] --> B[70 through G]
 B --> H[H operations]
 H --> I[I publication]
 I --> J[J legacy retirement]
 J --> K[K retention and inspection]
 K --> L[L lifecycle]
 L --> Z[Stop scratch cluster]
```

## Implementation and verification sequence
1. Compose the existing 70-step prefix with the fixed five historical sources. Check the existing 64 and 70 modes remain unchanged.
2. Add nine harness regression cases: prefix/order and role, changed bytes, missing pin, wrapping mismatch, duplicate prefix path, cumulative budget, exclusive options, exact execution ordering, first failure. Expected total 68 Python tests.
3. Manual Backend CI runs independent 64-, 70-, and 75-step scratch clusters and source preflights. Inspect the first actual failure without weakening ACL or role predicates.
4. After the installation checkpoint passes, design separate synthetic operational checks for budgets, exact one-use operations, accounting, recovery and concurrency. Later dependency reconciliation, independent fencing and frontend integration remain required.

No new UI or user-facing behavior, no manual change, no activation, no deployment, no live database or provider access. The 75-step native execution is still pending.
