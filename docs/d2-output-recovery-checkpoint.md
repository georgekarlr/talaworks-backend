# Comparing a restored database with its source

22 December 2026 · Manila · [Staff output rehearsal](d2-output-replacement.md#account-and-workflow-acceptance)

**Keep the upgrade on hold.** The project dashboard reported that the Free plan excludes scheduled project backups. No isolated project branch was listed. An independent backup may exist elsewhere. No hosted archive or successful hosted restore was verified.

## Source observation

| Read-only observation | Result |
| --- | --- |
| PostgreSQL and migration history | Healthy primary on 17.12 with 98 migration entries through `20261220153903` |
| Application tables | All 58 ordinary or partitioned tables across four private schemas had row security enabled |
| Account and workflow definitions | The 41 selected routines and their checked privileges matched the acceptance test |
| Staff output | Original installation, 32 quota meters and no new replacement history tables |
| Switches | Intake, processing and attachment planning were active. The ordinary installation guard would stop the change. |
| Planned lock targets | Nine matched and no conflicting or queued locks appeared in the sample |

The [reviewed metadata](../scripts/output-recovery-baseline.json) excludes the observation time and record digests. Two independent reads of the same primary returned the same metadata. A quiet lock sample can change immediately. The reads did not freeze writes, reserve a window or create a backup.

## What the comparison catches

An old archive can restore cleanly while losing a submission and restoring access that someone revoked later. The [comparison tool](../scripts/output-recovery-checkpoint.mjs) generates one SELECT that combines the existing policy, maintenance, installation and account checks with a [catalog comparison](sql/d2-output-checkpoint-catalog.sql). All selected rows share one statement snapshot.

The catalog covers migration versions and names, selected private schema objects, roles, memberships, table and column grants, policies, constraints, indexes, triggers and application routines. The record checks use ordered SHA-256 digests across 13 projections. They cover account and session identifiers, selected access states, group permissions, submission revisions, receipt links, case states and event transitions. Identifiers stay in the database. The tool does not select credentials, email addresses, answers, decision text or document names. Keep the resulting digests private.

## Rehearse without a hosted connection

Use Node 24, the backend dependencies, PostgreSQL 17 with pgcrypto, and tar. Put initdb and pg_ctl on PATH and run as a non-root user from the backend root.

```sh
node scripts/check-output-replacement.mjs --checkpoint
```

All five groups passed in disposable PostgreSQL 17.12. The test used synthetic sign-ins and loopback HTTP. It captured a stopped cluster before submission and again after submission, staff review, removal of one applicant session and revocation of one staff membership.

| Restore or deliberate change | Result |
| --- | --- |
| Earlier archive | Matched its original sample. Comparison with the later cutoff flagged sessions, memberships, submissions, events and workflow. The old sign-in worked again, the staff inbox was accessible and the receipt was missing. |
| Cutoff archive | Matched the later sample. The removed sign-in and revoked staff account were denied. The other sign-in retained the receipt and the owner saw the case in review. |
| Change only a receipt or substitute session IDs without changing the row count | Detected in the corresponding record group |
| Change a migration name, column grant, row security, switch or staff role | Detected in the affected report or record group |
| Malformed input, duplicated sample, queued lock or local synthetic schema presented as the hosted source | Rejected |

## Check an isolated restore

1. Record the approved source, intended recovery point, application revision, responsible operator and last accepted write. Arrange a consistent cutoff for application and identity changes. Account for any later writes or revocations before opening traffic. If there is no reliable cutoff, stop.
2. Use the same reviewed revision and database session settings on both sides. Generate the query locally. Run it in an authorized read-only session as the restricted database owner on the source. Use a bounded statement timeout. The query scans and sorts the selected records. A timeout, missing privilege or incomplete result stops the check.
3. Save only the single JSON value from the checkpoint column in a protected location outside the repository. Check it against the baseline before relying on a backup.
4. Verify the archive identity, integrity and cutoff independently. Restore into a separate, isolated environment with outbound jobs and user traffic disabled. Keep the original database intact. Record the restore duration and check the target identity before capturing a later sample there.
5. Compare the two JSON objects offline. An error exits nonzero. Review every reported difference, including changes in provider-managed roles, search paths or server versions. Never edit a sample or regenerate the baseline to make a mismatch disappear.

```sh
node scripts/output-recovery-checkpoint.mjs --sql
node scripts/output-recovery-checkpoint.mjs --check "$SOURCE_CHECKPOINT"
node scripts/output-recovery-checkpoint.mjs --compare "$SOURCE_CHECKPOINT" "$RESTORED_CHECKPOINT"
```

The two environment variables above hold local paths to protected JSON objects. The tool accepts no database connection. It checks timestamp order but cannot establish that observations came from distinct systems or that the archive is authentic. The pinned baseline applies only to the reviewed pre-upgrade state.

6. Before any release decision, reconcile omitted data, provider configuration, storage object versions, outstanding operations, payment events and all changes since the cutoff. Recheck revoked access with the real identity provider, run applicant and staff journeys through the hosted gateway and measure the maintenance window in isolation. Keep traffic closed if prior access returns or a receipt is missing.

These checks do not compare case contents, credentials, every database object or external files. Supabase describes backup coverage and off-site exports in its [database backup guide](https://supabase.com/docs/guides/platform/backups). A successful comparison alone cannot establish recoverability.
