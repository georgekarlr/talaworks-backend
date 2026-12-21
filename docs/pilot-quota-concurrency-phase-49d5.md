# Phase 49D.5 — concurrent capacity admission

## Baseline and goal
Backend d28fe4a49d62aca91b5cabf0757484e693746e2c CI 49541005105: 626/626 on both Node versions, 12 core SQL inputs, selected hosted functions and actual quota accounting, billing admission SQL passed. Worker 49541005044 passed. No backup feature.

## Before/after, cause, decisions
Previous sequential regression proves transactional metering and completion but not behavior under overlapping requests. Reuse the existing observed-lock race harness, exact later trigger, actual core candidate tables and synthetic paid terms. Preserve original rollback-only pass. Repeat it to create a committed, disposable-only race checkpoint for separate PostgreSQL sessions. No new live database. Two different groups share an organization allowance; artificial pressure supplies limited headroom without a gigabyte allocation. Test direct distinct group-settings updates to isolate trigger quota locking from domain organization lock, then authenticated draft starts, same-key replay, and a paid term expiry committed while the next draft waits. Inspect actual blocking via pg_stat_activity/pg_blocking_pids, exact SQLSTATE and message, final row and reserve counts, independent JSONB-byte recomputation. No change to actual trigger or billing rules. Direct fixture updates test the trigger, not permissions.

## Architecture
```mermaid
flowchart LR
 A[Transaction A / group 1] --> Q[Shared organization quota row lock]
 B[Transaction B / group 2] --> Q
 Q --> C[Commit first]
 C --> D[Recheck capacity and term]
 D --> E[Commit or deny atomically]
 E --> V[Independent row and reserve audit]
```

## Implementation
1. Extract existing meter assertion into reusable session-local helper; unchanged formula.
2. Add guarded race setup after prior checks, commit only inside ephemeral cluster when runner explicitly requests it.
3. Reuse private socket admin and observed-lock helper for four races; verify independent totals after each. Keep ordinary rollback run first, bounded CI and cluster teardown.
4. Inspect CI, then review actual enrollment guard, file-mode and full hosted dependencies. No new product UI, design or manual changes.

## Limits
CI pending. Actual domain RPC lock ordering can serialize before quota lock, so direct trigger race separately isolates quota contention. Payment records and headroom are artificial. No actual enrollment guard, full migration replay, external payment/storage provider, production concurrency or release acceptance proven. No live changes or activation.
