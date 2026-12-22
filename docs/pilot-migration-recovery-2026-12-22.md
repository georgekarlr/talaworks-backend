# Pilot migration and archive recovery

22 December 2026 · [Earlier pilot restore](pilot-database-restore-2026-12-22.md) · [HTTP checks](pilot-http-authorization-2026-12-22.md) · [Workflow concurrency](workflow-concurrency-2026-12-22.md)

**Both checkpoints recovered in disposable PostgreSQL. Production recovery remains unverified.** The original pilot test stopped after attachment planning. This review combines the [pilot persistence branch](https://github.com/georgekarlr/talaworks-backend/commit/01f06b4b97925edf51c550d46c5be40bf0fdb541) with the [workflow concurrency branch](https://github.com/georgekarlr/talaworks-backend/commit/553509528bc0f32423720c0e66b750d89e41d0f9). The test uses a synthetic approved case with a revoked approver.

## Coverage

| Step | Observed result |
| --- | --- |
| Attempt attachment planning while intake is open | The migration refused the open gates. |
| Close both pilot gates and take the first archive | The source contained one submitted case with an approved decision and the original receipt. |
| Interrupt planning after the first table is created | A deliberate conflict on the second table aborted the transaction. Removing the test conflict returned the source to its original snapshot. |
| Run the ordered attachment changes | The 36 D2 candidates in the general SQL sequence and the two restricted runtime and role staging scripts passed. All 23 gates were closed. The four restricted roles had no login or elevated attributes. |
| Attempt recovery into a database with a conflicting schema | The single-transaction restore failed with the expected schema error and left that database unchanged. |
| Recover the original and upgraded archives separately | Each restore used a fresh database. The source remained intact. The original had two closed gates. The upgraded database had 23. The receipt, decision and access rules survived. |
| Check permissions | The applicant retained their receipt. Unrelated and revoked accounts remained blocked. The owner could close the case inside a transaction that rolled back. HTTP runs exercised account isolation, revocation and closure in separate clones before migration and after both restores. |

The migration test never applies an archive over its source. The database-level checks use real PostgreSQL roles and functions. Identity and PostgREST responses are simulated. No live identity, payment, file transfer or customer record is used.

## How the comparison works

The [restore runner](../scripts/disposable-pilot-restore.sh) compares schema, privileges, records and sequence values. It retains the existing normalization for generated dump restriction keys and column version numbers. Both database versions also printed two identifier checks differently after restoring the upgraded archive. PostgreSQL expanded the length range into two comparisons and removed one pair of parentheses around the conjunction.

The [comparison](../scripts/compare-pilot-upgrade.py) accepts only the exact two reviewed transformations. All other bytes must match. Separate [SQL checks](../tests/sql/pilot-restored-identifiers.sql) evaluate the actual validated constraints before and after restore. They accept a single character, allowed punctuation and 512 characters. They reject empty strings, 513 characters, slashes and spaces. Local negative controls changed a limit, a conjunction, an alphabet, a grant, a row, a cast and a constraint keyword. Each change failed comparison. After permission tests the restored database must match its own initial snapshot exactly.

## Reproduce

Use an unprivileged Linux account, Python 3, and matching PostgreSQL 16 or 17 tools on PATH, including pgcrypto, pg_dump and pg_restore. The HTTP mode also needs Node 22.18 or newer and locked dependencies. Run from the backend root.

```sh
bash scripts/test-disposable-postgres-prerequisites.sh
bash scripts/test-disposable-postgres.sh --pilot
npm ci --ignore-scripts --omit=dev --no-audit --no-fund
bash scripts/test-disposable-postgres.sh --pilot-http
```

Both pilot modes passed on PostgreSQL 16.16 and 17.12. Two staff lock orders and four quota races passed per run. All 28 prerequisite checks passed. The combined PostgreSQL 16 general suite also passed 111 ordered inputs and 32 concurrent scenarios. This workspace disallowed Unix sockets. Local copies used fresh password-authenticated loopback clusters with endpoint and directory checks. The committed runner still requires private Unix sockets. Native CI on the combined revision remains separate.

## Limits before a release

- The rehearsal covers the D2 sequence using repository SQL. It excludes subsequent hosted changes, platform-managed authentication, external storage, scheduled work and payment events.
- The archives share an existing cluster and its roles. Restoring a database does not remove cluster roles created by a migration. Verify roles, ownership and grants independently before switching traffic or reapplying migrations.
- The test assumes a frozen source. It does not recover writes made after the archive or measure a recovery time objective.
- Before a hosted change, verify an isolated restore of the intended deployment snapshot, establish the write cutoff and reconciliation procedure, test protected account journeys, and identify the compatible application version and rollback owner. Any missing receipt, changed grant, reopened gate or failed restore stops the release.
