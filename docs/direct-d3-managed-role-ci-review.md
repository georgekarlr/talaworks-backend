# D3 manual CI execution path for PostgreSQL 17 role review

## Goal and decision
Obtain actual native PostgreSQL role-creation evidence using the existing manual Backend CI workflow, without provisioning a live database or changing any production migration. The local review environment has no PostgreSQL server/client executables or Docker and package-host DNS resolution is unavailable. The connected GitHub tools do not expose workflow dispatch. Keep the review branch inactive and preserve the manual-only workflow trigger, existing Node test jobs, application UI and user manual.

## Before and after
Before: the fixed managed-role experiment was locally tested only through mocked subprocesses; it needed a real PostgreSQL 17 runtime. After: the existing Backend CI workflow has an additional branch-scoped job which builds a small Debian trixie runtime containing PostgreSQL 17 and Python 3, then runs the real experiment in a restricted disposable container. Debian trixie provides PostgreSQL 17 (https://packages.debian.org/source/trixie/postgresql-17). The existing workflow already exists on stage-1; the review branch alone receives the additional job. This preserves the default-branch workflow prerequisite for manual dispatch (https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow). No default branch modification, merge, schedule or automatic trigger.

## General and specific logic
- The CI job runs only on workflow_dispatch at refs/heads/d3-recovery-operator-discovery, uses the existing pinned checkout action, disables persisted checkout credentials, inherits contents:read and has a 15-minute timeout. Existing Node matrix jobs still run on manual dispatch. No deployment or environment secrets requested.
- The runtime builder uses a temporary empty Docker context and a fixed inline Dockerfile, not application code or secrets in the build context. Package installation requires network during image build. Debian base tag and distro package versions are not digest/version pinned; this is a current PG17 compatibility experiment, not a reproducible release image. Record the resulting image ID and installed version in logs. Execute the locally built exact image ID.
- The runtime container has no network, runs as the unprivileged postgres OS account, uses a read-only root filesystem and source mount, drops all capabilities, disallows new privileges and bounds CPU, memory and process count. Only scratch /tmp is writable for the test harness and fresh PostgreSQL cluster; no host Docker socket, production credentials or live database URL is passed. This uses existing GitHub-hosted CI infrastructure, not a new hosted service. Docker and package availability, filesystem compatibility and actual PostgreSQL execution still require a real run.
- Run the four Python harness test modules first with bytecode writes disabled. Explicitly label their mocked database commands separately from actual SQL. Then run --review-role-creation with /usr/lib/postgresql/17/bin. The fixed experiment creates only local roles, tests native grantor membership and temporary grant restoration, and rolls back and removes its scratch cluster. Any failure propagates as a CI job failure. No historical SQL chain or fixture installation, acceptance or release authorization.

## Architecture
```mermaid
flowchart TD
 M[Manual Backend CI on review branch] --> N[Existing Node test matrix]
 M --> B[Build Debian PG17 runtime using empty context]
 B --> I[Network-disabled non-root container]
 I --> P[Python harness regression suite]
 P --> R[Actual native role creation experiment]
 R --> L[CI logs: pass or first failure]
 L -. verified runtime evidence required .-> H[Later hosted-role compatibility review]
```

## Manual execution
1. Open https://github.com/georgekarlr/talaworks-backend/actions/workflows/backend-ci.yml.
2. Select Run workflow and choose d3-recovery-operator-discovery, then Run workflow. Do not select stage-1. The existing Node tests also run. The person dispatching needs repository workflow access; standard Actions availability and quota policies apply.
3. Open the D3 PostgreSQL 17 managed-role experiment job. Review the exact checked-out commit, runtime/package versions and separately labeled actual SQL experiment. A mocked test PASS does not establish database behavior. A successful actual experiment must also complete cleanup and show successful job conclusion. If the build or SQL fails, inspect the first real failure, not the later cleanup alone. Do not relax archived guards.
4. Only after the actual SQL result is known, reconcile the managed installer with synthetic platform and domain schema prerequisites. The 123-source grouped inventory remains non-executable. Full manifest installation, accounting, concurrency, independent authority/provider proof and release verification remain outstanding.

## Actual verification
Re-ran all 34 Python tests locally against five source/test blobs matching the branch. Zero test failures. Bash syntax validation of the new script succeeded; parsed the exact updated workflow YAML locally and checked manual-only trigger, branch condition, contents:read, existing jobs and disabled persisted credentials. Git blob hashes of both new/updated files match local checked copies. The existing stage-1 workflow remains unchanged. All eleven backend capability definitions remain false and frontend hard-off guard remains false. No Docker build, GitHub workflow dispatch, actual PostgreSQL server, full CI, database migration, infrastructure provisioning, UI/manual change or deployment occurred. This is a runnable CI path, not a passed PostgreSQL experiment. Stage 8 remains partial.
