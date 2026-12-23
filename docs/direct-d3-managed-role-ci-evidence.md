# D3 actual PostgreSQL 17 role experiment — CI evidence

## Observed result
Manual Backend CI run [49007496524](https://github.com/georgekarlr/talaworks-backend/actions/runs/49007496524), tested review head e3b6b6dc330906ee0a4f6f86a2a69cbeb8fdf5f0. Completed successfully. Logs dated 2026-12-12 UTC (2026-12-13 Philippine time). The workflow job logs were retrieved and inspected, not inferred from the green workflow status alone.

| Job | Job ID | Observed results |
|---|---|---|
| Node 22.18.0 backend tests | 150738426639 | 494/494, zero failed/skipped/cancelled; dependency audit reported 0 vulnerabilities |
| Node 22.x backend tests | 150738426083 | Node 22.24.0; 494/494, zero failed/skipped/cancelled; dependency audit reported 0 vulnerabilities |
| D3 PostgreSQL 17 managed-role experiment | 150738426394 | 34/34 Python harness tests, then actual PostgreSQL experiment completed successfully |

Both Node jobs executed the repository npm test command under the configured network-isolated test step. This is 494 backend test cases repeated on two runtimes, not 988 unique tests. This evidence does not establish a full TypeScript typecheck, frontend build, Workers compatibility or provider integration.

## Actual database evidence
The role job reported PostgreSQL 17.12 (Debian 17.12-0+deb13u1); runtime image ID sha256:9928a30301e6e1888ee11e06bc4b8526265b92dfb0db78baf04e42ae6932d0e9. The image ID identifies the observed run, not a pinned future build.

After the explicit actual-experiment log marker, the logs show initdb, server startup, a committed scratch-only non-superuser installer bootstrap, separate creator connection, CREATE ROLE, successful original automatic-membership assertions, scoped GRANT ROLE, SET ROLE, RESET ROLE, REVOKE ROLE, successful restoration assertions, ROLLBACK and successful server shutdown. The final actual-experiment PASS appears after shutdown. The earlier mocked PASS lines are not counted as actual database evidence.

The tested generic role experiment establishes that the historical grantor/options pattern can arise naturally from a non-superuser CREATEROLE installer under a bootstrap superuser named supabase_admin in PG17. It also establishes the tested temporary role grant/revocation behavior. No TalaWorks domain schema, historic machine-role foundation, Auth relation ownership, registry tombstone, quota or recovery candidate was installed in this experiment. The source inventory remains non-executable. No production authority, credential or provider proof follows from this result.

## Next implementation boundary
1. Preserve the proven role experiment and its original test commit. Prepare a separate managed disposable bootstrap path for the real legacy schema, not a broad change to the existing full runner. Audit required database/schema ownership and CREATE/USAGE privileges, synthetic Auth ownership and the pgcrypto extension, and the non-superuser creator model. The old platform fixture assumes the bootstrap role is absent; it cannot be replayed unchanged in the managed path.
2. Use the actual reviewed legacy SQL sources and recovered 13D10A foundation, then run the existing read-only role baseline probe at its original boundary. Do not seed the expected role grantor rows or bypass predicates. Capture actual first failure; no assumed full-chain pass.
3. Resolve subsequent exact body/ACL and registry-transition prerequisites using a synthetic-only environment, then establish the complete executable dependency manifest. Run full SQL/catalog/closed writer, populated quota and concurrent transaction verification. Separate independent authority/provider evidence and full frontend/Workers integration remain required.
4. Maintain all disabled capabilities and manual-only CI. This evidence is specific to the tested commit; subsequent code changes require fresh verification.

## Scope
Evidence-only documentation increment. No application code, SQL, capability flags, workflow configuration, deployment or user manual changes. Stage 8 remains partial.
