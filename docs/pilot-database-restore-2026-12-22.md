# Pilot database recovery rehearsal

22 December 2026 · Manila · [Previous staff concurrency checks](pilot-staff-concurrency-2026-12-22.md)

[Extended migration and recovery checks](pilot-migration-recovery-2026-12-22.md) cover all 38 D2 scripts. The results below describe the earlier single-migration rehearsal.

The original pilot tested recovery after the attachment planning migration. It uses the approved case from the two staff concurrency tests, including its receipt, audit history and revoked approver. All accounts and records are synthetic.

## What the check proves

1. With intake still open, the migration must fail with the specific gate error. An unrelated error fails the test.
2. The runner closes intake and processing, saves the baseline and creates a PostgreSQL custom archive. It then applies the actual planning migration and verifies that the new table exists and all three gates remain closed.
3. The runner restores the archive in a single transaction into a fresh sibling database. The migrated source stays intact. The restored database must match the pre-migration export and have no attachment planning table.
4. The test enables processing inside a transaction. The applicant must see the original receipt and approved decision. Anonymous and unrelated accounts must be denied, the revoked approver must have an empty inbox and no authority to close the case, and the owner must be able to close it.
5. The test rolls back those temporary changes and compares the database again. The disposable databases and private archive are removed by the runner.

The comparison includes schema, grants, functions, records and sequence values. It excludes per-export psql restriction keys and normalizes only the generated numeric pg_attver option on individual fixture columns. The archive itself is unchanged. Two local negative controls introduced a new table grant and a modified case event separately. Both caused the comparison to fail.

## Running the checks

Use an unprivileged Linux account with PostgreSQL 16 including pgcrypto, pg_dump and pg_restore on PATH. The TLS check also needs OpenSSL, Node 22.18 or later and the locked dependencies.

```sh
bash scripts/test-disposable-postgres-prerequisites.sh
bash scripts/test-disposable-postgres.sh --pilot
npm ci --ignore-scripts --omit=dev --no-audit --no-fund
bash scripts/test-disposable-postgres.sh --tls-node
```

The local restore passed on PostgreSQL 16.2 and 16.16. The latter also ran the full pilot suite including quota contention. This workspace required temporary authenticated loopback settings with checks on the cluster directory and endpoints. The checked-in runner retains its private socket checks. Review the Backend CI results for the exact commit to verify the native paths.

## Release scope

This is a frozen, single-database recovery exercise with existing cluster roles. It does not test restoration of cluster roles, hosted authentication, writes after the backup, provider data or object storage. It leaves production and the application unchanged. Before release, repeat the approved migration and recovery sequence against an authorized deployment snapshot and verify dedicated hosted accounts. QR Ph and storage remain simulated.
