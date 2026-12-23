# Phase 49D.2 — real PostgreSQL core pilot authorization

## Goals and baseline
Frontend 9cdfe629a177cf772ebdb33c9b3b907adc12ab17 CI 49533575188 passed 197 Node tests and full browser workflow. Frontend 7ae2631609a298df7356e5a16c00aa47a2747398 read-only hosted catalog review: 26/26 wrappers and delegates; 50 RLS-enabled private tables, zero direct client grants. Its CI was still running when this increment began. Backend 7f66ba410b45bc1c1fc82145ebb6e6a394d3125a already has 626 tests per Node version and separate billing SQL CI. No backup feature.

## Before/after, cause and decisions
The core application browser and HTTP journey use a synthetic provider, while the integrated backend CI currently runs only the narrow billing SQL suite. Actual C2/C3/D1 candidate sources and rollback regressions already exist. Reuse ordered disposable PostgreSQL runner with a focused --pilot prefix through one new consolidated test, preserve default full sequence and optional TLS modes, add independent CI job. No new production runtime code, SQL privileges or migration. The new test uses real public wrappers under anon/authenticated roles and synthetic JWT claim/session fixture; no real JWT verification, real Supabase, provider, user data or network. A three-account, two-tenant scenario tests invitation recipient/replay, role isolation, idempotency, stale write denial, receipt ownership, foreign group/record denial, actual staff closure, membership revocation without losing personal receipt, rejoin without old grants, mismatched/deleted session denial. The existing preceding SQL tests remain unchanged.

## Architecture
```mermaid
flowchart LR
 A[Synthetic Auth rows and claims] --> R[Real PostgreSQL client roles]
 R --> W[Actual C2 C3 D1 public functions]
 W --> D[Candidate private routines and tables]
 D --> T[Positive and denial assertions]
 T --> Z[Rollback and destroy disposable cluster]
```

## Implementation
1. Add consolidated SQL fixture after existing data-processing regression, require fresh socket-only fixture, rollback all changes.
2. Add --pilot mode to the existing runner, retaining single ordered sequence and preflight; CI runs under ordinary runner user, PostgreSQL 16, private Unix socket, no external database connection.
3. Add independent CI job to the review branch; run and inspect actual SQL results before claiming pass. Preserve existing full regression and Worker CI.
4. Next compare later hosted candidate migrations and actual final schema; verify closed admission gates and cross-tenant behavior at exact target revision before any separate hosted acceptance.

## Limits
CI pending. This executes the original C2/C3/D1 candidates, not all 74 later hosted migrations and not actual Supabase Auth/PostgREST. A fresh cluster is a test fixture, not an additional live environment. No UI, user manual, production configuration, grants, storage, payments, external identity, deployments or live schema changes.
