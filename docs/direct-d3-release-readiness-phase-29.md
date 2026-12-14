# D3 release readiness — phase 29: verification execution path

## Goals and decisions
Continue from 5a41ee9ef6c6384d9fef44be3a5f2a5c58fcd923. Prioritize the accumulated integration and persistence verification backlog rather than adding more unexecuted operational contracts. Local checkout download failed DNS; PostgreSQL executables absent and current Node v22.16.0 below minimum 22.18.0. Add an opt-in job to existing manually dispatched Backend CI, default false, on stage-1 (repository default branch). Preserve existing Node test job unchanged and do not add push/PR/schedule triggers. Do not dispatch or claim an actual CI run. No production credentials, application secrets, DB service container, live DB, provider calls or deployment.

## Cause / before and after
| Concern | Before | Verification path |
|---|---|---|
| Full joined/runtime suite | Existing manual Backend CI | Existing supported Node matrix unchanged |
| Six PG16 rehearsals | Separate local aggregate runner | Optional job in same manual workflow |
| Local environment | Missing PG16; root UID; unsupported Node | Hosted nonroot runner with explicit preflight |
| Test identity | Local incomplete source | Exact workflow checkout SHA and clean status |
| Networking | Individual private socket clusters | Additional isolated network namespace and cleared environment |
| Publication persistence | Synthetic fixtures only | Still unverified; no new adapter until results reviewed |

## Architecture
```mermaid
flowchart LR
 M[Manual Backend CI on stage-1] --> N[Existing supported Node matrix]
 M -->|Opt in d3_persistence| P[PG16 and checkout preflight]
 P --> I[Unprivileged isolated namespace]
 I --> R[Existing six-fixture aggregate runner]
 N --> V[Review actual logs]
 R --> V
 V --> G[Release remains NO-GO]
```

## General and specific logic
- Existing manual-only trigger and read-only repository permissions retained. Boolean workflow input d3_persistence defaults false. Existing Node 22.18.0 and 22.x matrix, locked dependency install/audit and loopback-only npm test remain unchanged. New job is independent so Node and database failures remain visible separately.
- New optional Ubuntu 24.04 job checks checked-out HEAD equals GITHUB_SHA and worktree status clean, adds /usr/lib/postgresql/16/bin to PATH, uses existing prerequisite script to require PostgreSQL 16 initdb/pg_ctl/psql and nonroot runner. No dependency installation added to this job: if hosted image lacks tools, fail clearly before any cluster starts. Runner image/tool presence has not been established by an actual CI run.
- Use existing CI pattern of sudo unshare --net, bring only loopback up, run as original unprivileged user, clear environment except PATH/HOME/LANG/CI, invoke fixed-list scripts/test-disposable-d3-persistence.sh. The six child runners use their own temporary Unix sockets and synthetic databases; no external service access or inherited app connection parameters. Actual network isolation and fixture correctness require runtime verification. Job timeout 20 minutes; no deployment, token persistence, write permissions or secrets references. No new production code or SQL in this phase.
- Phase 28 canonical reference contract is still structural; actual database publication must await the joined and PostgreSQL results. In particular, do not equate the Phase 24 synthetic JSONB digest with the Phase 28 exact canonical record bytes.

## Verification
Executed Node v22.16.0 isolated Phase 28 rerun: eight tests passed, zero failures. Strict TypeScript 5.8.3 no-emit passed on the exact three local source/test blobs (admission 2ee05c4bac3b27f887d1ad13cc4a68ae951e3a91, publication core 782c45e88e2f263f5ec080e6362afc2484623543, tests d06041b6dbe8fcd7c2642b812b03e7239554b224). Earlier 84 cases were not rerun. Local YAML parsed with BaseLoader and checked manual-only trigger, default false, read permissions, job condition, no service container or secrets; all four shell run blocks passed bash -n. Locally verified workflow blob 3b1cba293a931668415d621278b52ed29cc666e6. No Actions schema validation or execution; no PG16/actual database rehearsal, full project or joined execution. Local UID 0 and git DNS failure remain blockers. Connected GitHub operations do not expose initial workflow dispatch; no manual runs reported for predecessor SHA. All eleven release gates remain false.

## Steps to execute and review
1. In repository Actions, choose Backend CI, Run workflow, branch stage-1, enable d3_persistence and manually start. Normal manual verification without the checkbox still runs just the existing Node job. If hosted PG16 preflight fails, use a supported nonroot isolated checkout with PG16 on PATH and run bash scripts/test-disposable-d3-persistence.sh.
2. Inspect exact revision, both Node matrix runs, all six database runner results and logs; fix concrete failures before claiming integration or durable persistence. The workflow requires a human dispatch; this report does not claim it ran.
3. Only after successful verification, design/implement canonical durable publication attempt storage, exact byte binding, atomic revision/high-water CAS, and read-only historical reconciliation with real rollback/restart cases. Independent trust acquisition, all-domain allocation, authentic signatures/evidence, full coverage, actual provider guarantees and production release remain unresolved.

## UI/manual/release
Application frontend and user manual unchanged; optional CI checkbox is a development workflow control, not an application UI. No live migrations, credentials, provider operations or deployments. Release NO-GO.
