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

## Self-hosted authentication and dashboard writes

Use the existing Node service behind a TLS reverse proxy on the frontend origin. Route `/api/v1/` to Node, preserve the path, Origin, Authorization and TalaWorks headers, disable caching and avoid automatic retries of writes. Build the frontend with `VITE_TALAWORKS_API_URL=/api/v1` and set `FRONTEND_ORIGIN` to the exact browser origin. This profile still uses the configured Supabase Auth and database contracts.

1. Provide `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY`. Supply `TALAWORKS_AUTH_PRIVATE_KEY_PEM`, `TALAWORKS_AUTH_KEY_ID` and `TALAWORKS_AUTH_CHALLENGE_SECRET` through protected server configuration. Match the database challenge configuration. Check readiness, encrypted login and the signed-in session before allowing writes.
2. Enable `TALAWORKS_GROUP_DIRECTORY_ENABLED`, `TALAWORKS_GROUP_INTAKE_SETTINGS_ENABLED`, `TALAWORKS_DATA_INTAKE_ENABLED` and `TALAWORKS_DATA_PROCESSING_ENABLED` for the approved data workflow. Set `TALAWORKS_DASHBOARD_READS_ENABLED=true` for Action Center list and count, queue pages, agenda and analytics.
3. After verifying those reads, set `TALAWORKS_DASHBOARD_WRITES_ENABLED=true` to require a current native identity on sign-in and dashboard requests. This adds scoped notice acknowledgements and preferences, task detail, assignment and handoff. The database enforces permissions and revisions. Reload on conflict. Preferences do not dispatch mail through Node. The dashboard adapter does not handle group publication.
4. For optional session rotation, enable both `TALAWORKS_SESSION_RENEWAL_ENABLED` and `VITE_TALAWORKS_SESSION_RENEWAL_ENABLED`. Verify rotation, access revocation and sign-out. Remembered-device cookies remain specific to the Worker profile.

The two dashboard switches default off. Restart Node after a configuration change. Disable writes first to return to the dashboard read adapter, then disable reads to withdraw the dashboard routes. These switches do not disable existing application commands. The dashboard limit is 30 requests per verified account per minute per process. Keep shared limits at ingress when scaling out. Verify the deployed identity provider, database policies and supported workflows before redirecting live traffic.

## Local checks

Use the existing Node environment and backend dependencies. These exercises use synthetic data, loopback or in-process requests and simulated database responses. They accept no production endpoint.

- Run `node --experimental-strip-types --test tests/standalone-workflows.test.mjs` for encrypted login, session rotation, notice changes, assignment, handoff, stale requests, access revocation and logout with a disposable database.
- Run `node --experimental-strip-types --test tests/dashboard-reads.test.mjs tests/http.test.ts` for read permissions, scope checks, response filtering, throttling and existing HTTP behavior.
- Run `node --experimental-strip-types scripts/check-local-api-capacity.mjs` for bursts at 1, 8, 32 and 64 clients. Add `--steady` for 9,000 requests across eight clients. The mix is session, capabilities and organization reads, with 20 ms simulated verification and 45 ms simulated database time for RPCs. It exercises the standalone request pipeline separately from dashboard reads.
- Run `node --experimental-strip-types scripts/check-dashboard-capacity.mjs` for parallel queue, agenda, analytics and Action Center calls through the production Web Request handler. Only the request object uses the production host string. An injected transport checks the RPC, actor token and payload in memory. A separate drill checks four upstream timeouts, one access denial and four recovered responses.

The drills verify application behavior and local alert classification. They cannot establish provider throughput, real browser rendering, service-level capacity or operator acknowledgement. For a live incident, confirm receipt, log the acknowledgement time, check the affected routes against upstream timings and verify recovery before closing.
