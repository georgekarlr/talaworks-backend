# D3 release readiness — isolated environment preparation

## Goal and decision
Stop treating source inspection as runtime verification. Prepare an explicitly local, synthetic review environment. Do not install packages, dispatch CI, connect to hosted resources, apply migrations or activate gates from this document. The exact backend/frontend review revisions at the start of this task were 53bbab70ee1e03345054cafd983d1cfe95d7955e (stage-1) and 40e9c1e75028947222c44ed8a2936b266f69600a (main). Select and record the final review commits before testing; any subsequent change requires renewed evidence.

## Specific cause and solution
Current execution environment: Node 22.16.0 (backend requires >=22.18.0), npm 10.9.2, global TypeScript 5.8.3 (frontend uses its own locked compiler), no bun, initdb, pg_ctl, psql, Docker or Podman, no complete dependency checkout, root account, and unshare --net rejected with Operation not permitted. Add a read-only local preflight to report all detectable blockers together. It checks the pinned backend HEAD, clean status including untracked files, minimum Node, npm, lockfile/dependency directory presence, PostgreSQL 16 binaries, unprivileged identity and network namespace capability. It does not prove dependency integrity or isolation; it never returns production readiness.

## Review topology
```mermaid
flowchart LR
 C[Exact clean source revisions] --> P[Local prerequisite report]
 P --> D[Locked dependency preparation]
 D --> N[Isolated unprivileged test account]
 N --> U[Unit / TypeScript / browser / Workers]
 N --> S[Disposable PostgreSQL 16]
 S --> R[Closed catalog / synthetic transactions]
 U --> E[Recorded test evidence]
 R --> E
 E --> G[Independent release review; gates remain false]
```

## Step-by-step review sequence
1. Use a dedicated disposable VM or reviewed CI worker. Clone both exact revisions using authorized repository access, then disconnect repository credentials from the runtime. No hosted credentials, copied tenant records, service bindings or provider keys. Keep dependency installation separate from network-isolated test execution. Inspect lockfiles and existing manual workflows before installation.
2. Backend: use a supported pinned Node version from backend-ci.yml; locked npm ci with scripts disabled, review dependency audit, confirm unchanged lockfile. Frontend: use the declared Bun/package lock and compiler, frozen installation, run project lint, tests and build. Record exact runtime versions, lockfile digests and commit IDs. An installed directory alone is not evidence of integrity.
3. Run bash scripts/check-d3-review-environment.sh /absolute/local/backend-checkout EXACT_COMMIT as the unprivileged local test account. Exit 64 means invalid invocation, 2 means blocked, 0 means detectable prerequisites present only. A namespace check is not proof that actual test processes are isolated. Review existing loopback-only manual backend CI and Worker compatibility workflows; no deployment credentials or external networking during tests. Verify egress is blocked before any test invocation.
4. Run the full backend suite, frontend suite/build and D3-specific Workers/browser tests. The existing Workers compatibility entry does not mount D3 and its result alone is insufficient. Add synthetic role-specific serving and CORS tests before claiming D3 runtime coverage. Keep test keys ephemeral and outputs redacted.
5. Database: preserve the older disposable runner for its existing fixture chain. Build a separate synthetic PostgreSQL 16 clone with the exact historical private roles, auth fixtures and reviewed hosted prerequisites. The D3-aware alternative quota baseline expects 55 pre-quota tables, not the original 38-table baseline; never combine both. Confirm the 58/60/61 and subsequent source guards against the actual clone. No guessed migration list. Reconcile every dependency and prerequisite ACL/trigger before execution, then review the full closed chain through 81 proposed tables. Only in the named local disposable database tw_d3_recovery_review, using the Unix socket and postgres fixture identity, execute tests/sql/hosted-d3-recovery-closed-regression.sql. This catalog probe cannot demonstrate positive transitions or concurrency. Prepare separate synthetic transaction fixtures without weakening production constraints.
6. Capture failures as blockers; record test names, command exit codes, commit hashes and redacted outputs. Do not automatically rerun ambiguous commands, connect to hosted services or treat a prepared test as a pass. Full database integration, provider isolation and independent writer fencing remain prerequisites. See direct-d3-distributed-fencing-architecture.md.

## Actual local preflight results
The script was syntax checked with bash -n. On the current environment, it correctly returned 2 (not ready), reporting the missing exact checkout, unsupported Node, missing locked dependencies/PostgreSQL, root account and unavailable network namespace; npm was present. Missing arguments returned 64. Three synthetic local Git checks also behaved as expected: exact clean HEAD recognized, untracked file rejected, mismatched revision rejected. No full build, Node suite, database, provider or worker test was run by the preflight. No installation was attempted. The local script Git blob was a68c4cb04208a8d702a3071fac254c1061aaa98b.

## UI / manual
No changes to the existing interface, business rules or manual. Release remains NO-GO.
