# Managed storage pilot rehearsal

Use the backend checkout with Node 22.18 or later and PGlite. The rehearsal creates a new in-memory database. It needs no network access, service profile, provider key or live organization. Run the following from the repository root with the repository dependencies installed.

```bash
set -eu
node --test tests/managed-upload-readiness.test.ts tests/central-managed-bucket.test.ts tests/organization-storage.test.ts tests/managed-group-plan.test.ts tests/managed-preflight.test.ts tests/managed-bucket-probe.test.ts
node scripts/check-managed-pilot.mjs
node scripts/check-private-file-recovery.mjs
```

Both scripts resolve `@electric-sql/pglite` from the checkout or from the absolute module path in `TALAWORKS_TEST_PGLITE`. The rehearsal used version 0.6.4.

## Check the database before a single-file pilot

Run the [read-only report](../scripts/managed-upload-readiness.sql) from the backend root against the intended administrator service. It returns aggregate counts and switch names for applicant uploads and downloads of submitted attachments. It never selects key material or returns tenant identifiers. Keep the results private.

```bash
set -eu
: "${PGSERVICE:?Select the administrator service first}"
psql -X -qAt -w -v ON_ERROR_STOP=1 -c 'BEGIN READ ONLY' \
  -c "SET LOCAL statement_timeout='10s'" -f scripts/managed-upload-readiness.sql -c 'COMMIT'
```

The report has no automatic pass or activation action. A failed query leaves the database state unknown. Confirm the specific organization and group separately. Follow these steps in order.

1. Confirm a current paid file allowance and an active group in the same active organization. Check `activeGroupsWithAllowance`. Paused groups cannot be staged. Opening a group changes intake availability, so select a controlled pilot group.
2. Keep file services and retained capacity off while staging the central destination, enrolling the organization in file quotas and verifying the empty private folder. Check the bucket policy separately. Record the folder check and repeat it for explicit destination activation. A verified destination can still be suspended. Check `activeBudgetedDestinations` and the exact scope from the inventory below.
3. After destination activation, pause intake. Only the owner can edit and publish attachment rules while the group is paused. Use a current intake version with no submissions or earlier attachment publication. Check `pausedBudgetedDestinations` and `pausedPublishedPlans`. Publication must match the same destination and slots. A new intake version can invalidate an earlier plan. Leave intake paused during release preparation.
4. Review either managed cleanup with a working separate cleanup service or budgeted retained capacity. In retained mode, unresolved attempts keep consuming capacity. Confirm recovery procedures before accepting files. Switches alone cannot prove cleanup works.
5. Verify the database proof key matches the Worker through trusted provisioning. Check the signed call inventory and restricted permissions. `missingSignedCalls` and `unexpectedAccess` should be zero. The latter counts calls executable by anonymous or service roles. Review the exact authenticated grants and the separate session and metadata calls. Never grant a whole schema to clear a count.
6. Compare `closedOrMissingGates` with the intended release. Keep public access closed until the [Worker checks](../deployment/private-storage/README.md) are complete. Check eligibility, current settings and remaining capacity. At the controlled release, have the owner open file intake and check `activePublishedPlans`. Verify authenticated discovery, upload, submission, byte-for-byte download, denial to an unrelated account and interrupted transfer recovery. Pause intake and reconcile reservations if checks fail.

The report cannot verify provider credentials, the deployed Worker, signatures, account access or available storage bytes. Staff output uploads, released document downloads and multipart operations each require additional checks.

## Fixed managed storage

All managed organizations use the same private B2 bucket. Production uses `talaworks-production`. The group setup has no bucket selection or provider lookup. TalaWorks derives `org-<organization UUID>/<destination UUID>/` from the database. Two groups in one organization have distinct destination folders. The first write creates the visible path in B2.

Install [the central bucket migration](sql/central-managed-bucket.sql) once before the first managed destination. As the database administrator, insert exactly one row into `tw_attachment_http_private.managed_bucket_v1` with `account_id`, `bucket_id` and `bucket_name`. Supply only the provider identifiers. A change to this setting requires an explicit migration to reconcile existing bindings.

For each eligible group, use `tw_attachment_http_private.stage_central_group_v1` with the organization, group and new destination UUIDs, allocated bytes, destination attempt and byte limits, and global attempt and byte limits. It uses the fixed configuration and preserves the existing subscription, quota and service checks. A binding to a different organization or account fails atomically. External storage remains separate.

## Plan transfer key scopes after enrollment

From the backend root, use Bash with `PGSERVICE` set to the reviewed administrator connection. This read-only query takes the fixed account and bucket IDs and the active group inventory together. Pipe it directly to the planner. Do not supply identifiers or provider keys on the command line.

```bash
set -eo pipefail
: "${PGSERVICE:?Select the administrator service first}"
psql -X -qAt -w -v ON_ERROR_STOP=1 -c 'BEGIN READ ONLY' \
  -f scripts/central-managed-inventory.sql -c 'COMMIT' |
  node scripts/plan-managed-groups.ts --central
```

Check both the organization and group IDs. Only a row marked `binding-matches` provides the complete `namePrefix` for a transfer key. Never use the shorter organization `prefix`. A group awaiting allocation, without a current allowance or over its allocation limit has no usable scope. Paused groups are omitted.

An empty list means the bucket is configured and no active groups were returned. Missing configuration, a duplicate group, a mismatched binding or malformed input stops the entire plan. If either command fails, discard the output, reconcile the configuration and inventory, then run the query again. The older two-identifier command accepts legacy inventory arrays only.

Keep the inventory and plan private and credentials in the server secret store. This command does not contact the provider, create keys, verify a destination or enable transfers.

## What the checks establish

- The [central bucket test](../tests/central-managed-bucket.test.ts) checks two synthetic organizations and three groups, including folder isolation, missing allowances, paused groups and restricted inventory access.
- The [pilot rehearsal](../scripts/check-managed-pilot.mjs) runs the fixed bucket setup, group staging, inventory, quota enrollment, verification, activation and suspension functions from repository SQL. It checks the owner view at each step. The [fixture](../tests/managed-pilot-fixture.sql) supplies simplified tables, a synthetic actor and an allowance. Provider replies are simulated.
- The inventory includes active groups. Their combined allocations must fit the organization total. Paused groups can account for a difference. If the visible sum exceeds the total, discard the entire plan and refresh the inventory before issuing any key.
- A dry run leaves no verification record. An unfinished upload prevents recording. Activation requires a prior record and another check. Changing the service switch, group status, allowance or destination revision during that check must block activation.
- The rehearsal loses confirmation after a successful database commit. The coordinator must report an unconfirmed result. Reading the stored state determines the outcome without repeating the write.
- With public transfers closed, direct inserts test the three database admission triggers. Suspension must block new applicant reservations, staff output reservations and transfer attempts. It keeps the existing allocation and the 100 synthetic bytes already charged. The private file recovery script separately checks release after verified deletion.
- The organization detail response now includes the SQL projections for both storage meters. The fixture supplies membership data, access state and a synthetic subscription. The rehearsal verifies that staff receive neither meter. After expiration, the owner keeps usage and reservation totals without an active allowance or group directory.

Expect six passing pilot checks and four passing recovery checks. Any error leaves the rehearsal incomplete. A pass does not establish live billing, multi-session isolation, deployment readiness or actual provider access.

## Verify the owner view in Chromium

With the paired frontend checkout, Playwright and Chromium available, run from the backend root in Bash.

```bash
set -eo pipefail
node scripts/check-managed-pilot.mjs --owner-snapshots | (cd ../talaworks && node tests/browser/managed-storage-pilot.mjs)
```

This option writes only synthetic organization responses to standard output. The test sends them through the frontend client and settings screen using intercepted requests. It checks both owner layouts and a staff session. The browser also receives one deliberately inconsistent response to test recovery. The test exercises the local projection and client without deploying or calling a hosted Worker.

## Recover an interrupted operator command

Do not automatically repeat a record or activation command. On the same approved administrator connection, review the exact target using a read-only transaction in psql. Never paste provider keys into psql.

```sql
\set ON_ERROR_STOP on
\prompt 'Organization UUID ' org
\prompt 'Group UUID ' grp
\prompt 'Destination UUID ' dest
BEGIN READ ONLY;
SET LOCAL statement_timeout='5s';
SELECT enabled, verified_at, quota_bytes
FROM tw_identity.attachment_destinations
WHERE org_id=:'org'::uuid AND group_id=:'grp'::uuid AND id=:'dest'::uuid
  AND mode='talaworks_managed';
COMMIT;
```

An enabled row with a verification time means the destination is currently active. A disabled row may still carry an earlier check. Compare the time and allocation to the reviewed target. If the row is absent, inconsistent or ambiguous, stop and reconcile the stored state. Never infer permission to transfer files from this query.
