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

## Dashboard response times

The optional Node monitor adds two entries to each minute record, `dashboard.actionCenter` and `dashboard.groupDashboard`. They cover exact POST routes, including rejected requests. Query strings, other methods and unrecognized paths count only toward the existing service totals. The monitor retains no actor, organization, group, command, payload or URL. Fatal events stay separate.

1. Read `requests`, `clientErrors` (4xx), `serverErrors` (5xx) and `slowRequests` (at least 3,000 ms) for each route. These are subsets of the service totals. Keep the existing service-wide alert thresholds. An interrupted response increments only `disconnected`.
2. Sum counters per route over complete minutes and replicas. Each response counts in its completion minute. Take the largest non-null `maxMs` across those minutes. It is rounded down to whole milliseconds. A null maximum indicates no completed requests. Exclude missing heartbeats and investigate `telemetry_gap` before comparing windows.
3. The cumulative counts `under100Ms`, `under250Ms`, `under500Ms` and `under1000Ms` use strict upper bounds. For example, 97 under 500 ms out of 100 completed calls means 97% took less than half a second. Do not add these overlapping counts or infer an exact percentile from them.

For the hosted service, run the [read-only dashboard query](../ops/dashboard-latency.clickhouse.sql) in the Supabase ClickHouse log client with an explicit UTC interval of up to 24 hours. It reads the two exact POST RPC paths. It returns aggregate counts, the maximum and exact quantiles of available upstream timings. Check `unknownStatus` and compare `timed` with `requests`. Use `timed` as the denominator for latency counts. A missing panel or zero timings provides no latency evidence. Avoid averaging percentiles across windows. Rerun over the combined interval when supported.

Node measures HTTP response completion. Gateway timings cover upstream work only. A request rejected before an RPC can appear only in the API totals. Neither measurement includes rendering. Keep the two series separate and record sample size, deployment boundaries and gaps alongside any comparison. The query creates no monitor or database objects.

For a long response, run the [RPC delay check](../ops/rpc-delays.clickhouse.sql) over the same window. It shows minutes with a POST RPC taking at least one second or returning a 5xx. Compare the delayed dashboard calls with the count of other delayed requests and distinct routes in that minute. Other route names stay out of the results. The three-second count is included in the one-second count. Missing timings do not count as fast responses. An empty result can mean no traffic or missing measurements, so check the dashboard totals first. A shared minute alone cannot identify a cause or establish that an API alert fired.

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

## Private case documents on standalone Node

Production migration `20261228212411` adds a storage option without activating a destination. Keep the current Worker and B2 bindings on the hosted project. The direct database login remains disabled and lacks the required service permissions there. No service login, cleanup permission or transfer permission is granted by the migration.

For a separate Node installation that already satisfies the restricted Postgres transfer contract, keep the existing group, intake, planning, lifecycle, transfer and review gates. The application still needs Supabase Auth, its matching database project, the restricted TLS connection and the existing role-specific SQL services. A failed preflight prevents startup. Never substitute a privileged database connection.

1. Prepare a private persistent POSIX disk with the same ownership, mode and UUID marker requirements as [private owner storage](../deployment/private-owner/README.md). Keep it outside the web root and protect it from other writers. Pin the same disk on every replica. Do not reuse an ID for a replacement disk.
2. Use a new disabled and unverified managed destination without historical reservations. Provision only in an authorized standalone installation. The central registration trigger requires the database administrator, the direct login available there and a transaction-local `tw.provision_volume_id` matching the disk UUID. Use provider `posix_volume_v1` and the fingerprint from `volumeManifest`. The immutable binding and existing verification, capacity and lifecycle gates still apply. Never repoint a registered destination or infer that a provider switch moves existing files.
3. Set `TALAWORKS_ATTACHMENT_VOLUME_FILE` to a protected absolute file containing a JSON array of 1 to 32 records with only `destinationId`, `volumeId` and `root`. Use lowercase UUIDs and canonical absolute paths. Set `TALAWORKS_ATTACHMENT_VOLUME_REVIEWED=true`. Leave `TALAWORKS_ATTACHMENT_DESTINATIONS_FILE` empty and BYOS disabled on this process. The startup database check receives only destination, mode and fingerprint.
4. Enable staff output transfers, released downloads and multipart routes only through their existing individual review gates. Applicant attachments, staff drafts, released outputs and personal documents retain their existing authorization checks. Access is rechecked before downloaded bytes are released. No original upload name is used on disk. The current 10 MiB limit is unchanged.
5. For interrupted multipart uploads, resume the existing session. The adapter checks session identity, part size, order, checksums and the full published object. It can recover a lost acknowledgement without publishing again. A final object must pass readback before temporary parts are retired. The API has no deletion method for committed case documents. Quarantine partial writes, mismatches or an unavailable volume for operator review. Do not assume an abandoned upload released capacity. A separate authorized retention and cleanup service is still needed for these cases.
6. Before switching traffic, verify real role grants, the storage manifest, downloads after revocation, attachment recovery, release visibility and capacity accounting on the target. To withdraw the disk service, stop its traffic and disable transfers. Preserve every binding, disk marker, object and pending record.

## Workflow health checks

Run [the read-only queue check](sql/workflow-health.sql) through an authorized operator connection. It returns only signal names. An empty list means none of the selected conditions were present at the time of the query. No automatic scheduler or new recipient is installed. If monitoring periodically, treat query errors and absent samples as unknown health. Confirm consecutive deletion observations before escalating normal short transitions.

- `storage_recovery` flags frozen attempts or unpublished, uncleaned attempts more than 15 minutes past expiry. Check the corresponding ledger before recovery.
- `owner_pending` flags private uploads pending over 15 minutes. `owner_deletion_review` flags a deletion awaiting confirmation. Verify the original object before any capacity change.
- `mail_verification` covers missing or stale verification, a reported failure or an overdue check. `mail_delayed` covers overdue queued messages and stalled sends. `mail_delivery_review` covers recent failed or uncertain outcomes. Check the provider result before considering any resend.

Record the alert time, acknowledgement and recovery separately. The snapshot and synthetic fault tests do not demonstrate delivery to an operator.

## Document retention and capacity

Run [the aggregate reconciliation](sql/retention-capacity-health.sql) on an authorized operations connection after installing [the retention and pool guards](sql/retention-capacity.sql). The migration verifies the preceding function bodies and changes no retention settings. The snapshot reports database state only. It does not scan the provider, create cleanup jobs or send alerts.

- Compare `charged_bytes` with `assigned_bytes`. Each open applicant or staff output reservation counts once, including uploads still in progress. Reused references add no bytes. Fixed group assignments can contain unused space. Pooled groups keep at least one byte and their attempt budget is capped by the global limit.
- At organization level, assigned group space plus private owner bytes plus unassigned space should equal the allowance. Pending and deleting owner files count until removal. If `unknown_capacity` is positive, totals can be partial. Check entitlements and quota configuration before using them. Investigate any capacity alert, overdrawn destination, charge mismatch or pool mismatch. Never release a reservation or shrink a fixed allocation to make the totals agree.
- `due_ready` counts candidates awaiting the scheduled check. `due_held` covers rejected files past their waiting period that lack a supported, confirmed target. Inspect the provider binding, transfer kind, commit and dispatch evidence. Multipart and standalone volumes require separate handling. A missing policy prevents new claims. Already started jobs can finish after the policy is disabled.
- Review a growing queue, a claim older than 15 minutes or any release mismatch. Verify the original receipt, latest file use, pinned generation and removal evidence before recovery. Preserve all records and charges when verification is incomplete. A successful snapshot alone cannot certify a physical deletion.

### Competing cleanup workers

Apply [the claim recheck](sql/retention-claim-race.sql) after the retention and pool guards. A worker can select a file just before another worker claims or releases it. The scheduler now rechecks the reservation after obtaining the existing storage lock. Losing that race is an idle result. Other target errors still require review. Verify the installed function and existing grants, then check subsequent scheduled responses, pending jobs and reservation totals.

Run `node scripts/check-retention-concurrency.mjs /path/to/postgresql/bin` as an unprivileged user with local PostgreSQL 17 binaries, pgcrypto and the backend dependencies installed. The script creates its own temporary loopback database. It uses synthetic records and signed observations without provider calls. Eight workers must wait at the storage lock. Expect one initial claim, one retry of the same job after simulated lease expiry and one accounting release. A physical deletion needs separate evidence from a disposable managed group.
