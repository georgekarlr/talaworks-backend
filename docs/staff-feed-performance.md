# Staff workspace access and Action Center performance

The staff feed evaluates grants for the current actor and workspace, filters archived groups and inconsistent ownership, then checks membership once per distinct candidate organization. Only those organizations can contribute staff cases. An applicant's own case stays in the applicant feed. Stage access is still checked for each staff case. These results live for one statement and are never reused between requests. The public Action Center function also keeps its separate upfront workspace check.

## Running the checks

Use Node with the locked backend dependencies. Run `node --test tests/action-center.test.mjs tests/queue-session.test.mjs tests/stage-permissions.test.mjs` for the isolated application checks. For native timing and function counts, set `TALAWORKS_TEST_PG_BIN` to the absolute bin directory of a local PostgreSQL 17.12 installation with pgcrypto. Run `node --test tests/action-center.test.mjs` separately so other tests do not contend for the same CPU. The fixture creates a temporary loopback database and uses synthetic identities and entitlements. It does not connect to a payment provider or hosted database.

The benchmark warms each configuration twice and reports the median of 11 scoped feed queries. It compares one group with 64 groups in the same organization. Both contain one visible case. The native transaction counts calls to the membership function and asserts a single evaluation after the upgrade. Timings depend on the test machine. Use the call counts and identical returned rows as the repeatable checks.

## Deployment checks

Apply [the guarded migration](sql/action-center-membership.sql) after the earlier scoped Action Center change. It stops if the previous feed or membership definition has changed. Check that the deployed body matches, the owner and privileges remain unchanged, and the private feed cannot be called directly by client roles. Review the [Action Center error rate and upstream latency](service-monitoring.md#dashboard-response-times) separately from end-user page load time.

The queue and feed checks cover Viewer restrictions, read-only and hidden stages, switch of user, revoked membership or group grant, loss of seat, term expiry, organization separation and applicant access. The queue uses the existing isolated workflow fixture. The feed uses the deployed seat and stage rules with synthetic subscription periods and no legacy purchases. Live multi-account sign-off remains separate.
