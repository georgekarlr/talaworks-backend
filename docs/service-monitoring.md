# TalaWorks service monitoring

The production checks on 29 December 2026 used the current provider's monitors. The self-hosted adapter below is opt-in. It requires no vendor SDK, token, network destination or new dependency.

## Production thresholds

| Signal | Operator action |
| --- | --- |
| At least one 5xx in a minute on the web or API host | Check the route and deploy time. Distinguish unsupported paths from active customer journeys. Check upstream availability before changing routing. |
| At least three API requests taking 3 seconds or longer in a minute | Compare database timings, waits and API work. Check whether slow calls cluster in the same second. |
| At least one runtime failure in a minute | Check crashes, CPU and memory limits, and the last release. Count client disconnects separately. |

The initial thresholds are operational choices. Review noise against real traffic before treating them as service objectives. The current monitors evaluate once a minute and repeat after an hour while active. Email goes to the verified owner. Sample delivery was confirmed for all three. Record acknowledgement, impact, mitigation and recovery time during a controlled exercise or a genuine incident. Avoid forcing production failures.

## Run with a dedicated self-hosted Node API

1. Run `node --test tests/service-monitor.test.mjs` from the backend root.
2. Keep existing environment and startup options. Add `--import ./scripts/observe-api.mjs` to Node before the server entry point. For the standard start command use `node --import ./scripts/observe-api.mjs --experimental-strip-types src/server.ts`.
3. Collect JSON lines from standard error with service equal to `talaworks-api`. Each minute record contains the UTC minute start in milliseconds, finished requests, 5xx, slow requests, failures, disconnects and alert codes. Fatal exceptions emit immediately. A missed interval reports `telemetry_gap`. The monitor never logs headers, request bodies, credentials, URLs or exception text. The Node runtime and other loggers have their own logging policies.
4. For several API replicas, sum the counters by service and minute before applying `classify`. Deduplicate by service and signal. Have the external supervisor check missing heartbeats, restarts and resource kills. Use your ingress logs for web-host errors and requests that never reach Node. Avoid double-counting API responses in both places. Node measures completed HTTP responses, while the current provider measures Worker wall time, including background work.
5. Run the read-only query in [the PostgreSQL pressure check](../ops/database-pressure.sql) once a minute through an existing trusted metrics collector. Use a monitoring role with statistics visibility. It reports connection use against the configured cluster maximum, lock-waiting queries older than 30 seconds and transactions older than 60 seconds that are currently idle. A visibility error or a missed check requires investigation. Treat 80% connection usage as a preliminary warning. This query has no scheduler or email sender of its own.
6. Route signals through the host's existing notification service. Deliver samples, confirm recipient acknowledgement and compare both systems during cutover. Retire each existing monitor only after its replacement works. Removing the preload restores the original Node launch behavior.

## Production database revisions

The scoped feed and request-setting policies are installed in PostgreSQL. They require the existing TalaWorks schema and database roles. Neither needs a Cloudflare service. The SQL under `docs/sql` mirrors the two recorded migrations verbatim. Apply each only once, in its own transaction, and in version order. The guards intentionally reject a changed baseline. Run [the rollback-only regression](../tests/sql/service-performance.sql) with a database operator role. The D3 comparison requires the existing test group for nonempty coverage.

PostgreSQL 17 checks matched 20 expected rows across two accounts before replacing the feed. The new helper remains private. Existing RPC checks still enforce membership and workspace, and legacy requests still use all authorized workspaces. No end-user setting or workflow changed.
