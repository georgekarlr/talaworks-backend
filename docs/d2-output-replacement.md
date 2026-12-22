# Staff output replacement rehearsal

22 December 2026 · Manila

The [database candidate](sql/d2-output-replacement-candidate.sql) is private. It has no new service grant, HTTP route or application control. Run it only through the disposable tests below. Leave installed migrations and production switches unchanged.

## What the rehearsal verifies

A staff draft can have a slot limited to one document. Removing the original first creates a gap if a new upload fails. The private replacement operation binds a new reservation to the original in the same draft, slot, destination and revision. It reserves a separate object and counts both objects against storage. Ordinary uploads cannot use the replacement key or start a second transfer during the swap.

Verification still belongs to the existing publication command. The database marks the old object for cleanup in the same transaction as the verified commitment. The parent command advances the draft once. A later error rolls back both changes. A failed transfer leaves the original committed. The unsuccessful reservation can still require reconciliation or cleanup.

| State in the one-document test | Staff document counted | Charged bytes including 10 unrelated bytes | Approval |
| --- | --- | ---: | --- |
| Before replacement | Original | 50 | Available to approver |
| Reserved or failed verification | Original | 100 | Blocked |
| Verified swap, cleanup pending | Replacement | 100 | Blocked |
| Confirmed cleanup | Replacement | 60 | Available to approver |

All test modes use synthetic identities, destination bindings and provider responses. They exercise the repository’s draft, verification, readiness, release, applicant listing and charge retention functions. PostgreSQL also exercises multipart publication. These checks do not certify deployed service access, live object deletion or the full hosted quota system.

## Run from the backend checkout

For the in-memory tests, use Node 24 and PGlite 0.6.4. The package can be installed separately and selected with `TALAWORKS_TEST_PGLITE`.

```bash
node scripts/check-output-replacement.mjs
```

For two sessions, install the backend dependencies and put PostgreSQL 17 tools including `initdb` and `pg_ctl` on PATH. Run as a non-root user with the PostgreSQL pgcrypto extension available. This mode needs no PGlite package. It starts a new temporary cluster on loopback and removes it on exit.

```bash
node scripts/check-output-replacement.mjs --concurrency
```

Five groups passed in PGlite and PostgreSQL 17.12. They cover private access, reservation and quota checks, stale or expired work, unsupported cleanup and verified publication through release. PostgreSQL also passed four overlapping transaction checks. The second session waited on an observed database lock for each race. Competing keys produced one reservation, identical retries shared a receipt, a rollback allowed the waiting writer to proceed and duplicate completion advanced the draft once.

## Private staff cleanup

The two-session command also installs the [staff cleanup candidate](sql/d2-output-cleanup-candidate.sql) in the same disposable cluster after testing the original restriction. PostgreSQL 17.12 passed seven cleanup groups, four [recovery groups](#recover-an-interrupted-cleanup), eight [renewal groups](#renew-an-expired-cleanup-approval), five [multipart groups](#completed-multipart-uploads), ten [interruption groups](#interrupted-replacements) and sixteen [inspection groups](#uncertain-storage-replies) in addition to the nine baseline groups. PGlite runs the five original groups only.

The [existing charge guard](sql/hosted-atomic-removal-finalization-13d20f.sql) protects attempted staff files from premature release. The new candidate reuses the existing removal job table. Each job belongs to exactly one applicant or staff reservation. Deleting a published staff upload requires an acknowledged write or a complete multipart history, an exact publication receipt and an unchanged destination.

1. A committed replacement retires the original. Both objects remain charged. The staff author must confirm the retired reservation at the current draft revision.
2. A different active organization owner must approve the request. The applicant cannot approve it. Before dispatch the database checks the five-minute approval window, current membership, staff role, cleanup switches, object identity and destination binding.
3. The private operator records a one-use dispatch before calling the exact-version adapter. A writer assurance reference requires independent evidence that no other writer can recreate the object.
4. The adapter checks the generation and size, requests deletion and verifies absence. The database matches the observation to that dispatch. It records the receipt, freezes the attempt, releases the exact reservation charge, advances the draft and records the audit event in one transaction.
5. If only the database reply was lost, the original observation can be submitted again without another storage request. Unknown provider outcomes retain the charge and block approval. They require independent reconciliation.

The [cleanup checks](../scripts/check-output-cleanup.mjs) inject responses into the existing storage adapter. They cover the applicant path, revoked permissions, destination changes, missing write confirmation, wrong generation, lost replies, a version still present after deletion, invalid evidence, rollback and overlapping dispatch and settlement. A successful swap released only the 40 original bytes, preserving 50 replacement bytes and 10 unrelated bytes. Only the replacement reached the applicant.

## Interrupted replacements

The [interruption checks](../scripts/check-output-unused.mjs) distinguish a reserved upload from one that may already have reached storage. Run them with the two-session command. No private identifiers or new controls appear in the application.

| State of the replacement | Available recovery | Effect on capacity |
| --- | --- | --- |
| Claimed with no recorded storage request | The current draft author can confirm cancellation of the exact reservation and revision | Release only the replacement bytes and its pending attempt budget |
| First part confirmed, next part never requested | Within the valid session, read the saved progress and continue with the next part | Retain both charges |
| Request recorded with no confirmed outcome | Block cancellation and repeat writes pending reconciliation | Retain both charges |
| Stored or published version | Follow verification and the existing publication or cleanup process | Retain charges until the relevant checks finish |

For an unused single or multipart claim, the database takes the same budget lock as the first dispatch. It checks the draft and original, author permissions, destination, history protections and absence of dispatches or competing legacy sessions. A cancellation receipt, frozen attempt, released reservation, revision increment and audit record commit together. The original remains available for approval or a fresh replacement. A retry for the same cancelled claim returns its receipt without affecting a newer upload. No storage request or deletion is needed.

The tests force both orders of the race between cancellation and dispatch. Only one succeeds. Two competing cancellations return the same receipt. A failed audit write rolls the transaction back. The multipart restart check retrieves the confirmed first part from the database and completes a two-part upload in four operations including start and finish.

The no-dispatch rule assumes all writers durably register requests before sending them and the ledger has remained intact. Current trigger checks cannot detect a past database restore or an untracked writer. Suspend this recovery path if either is suspected. Expiration or an empty storage listing alone cannot establish that an upload never started.

## Uncertain storage replies

The [private inspection candidate](sql/d2-output-inspection-candidate.sql) covers a single upload or a multipart start, part or finish whose storage reply was lost. Use the two-session command for the [signed inspection tests](../scripts/check-output-inspection.mjs). A positive inventory match records what was visible at the time of inspection. The original remains committed, approval stays blocked and both reservations stay charged.

1. An active manager or staff member with the Owner role requests inspection of a specific replacement and revision. The operator must be distinct from the author, applicant and organization owner. The database identifies the outstanding operation and binds the request to the operator’s current session.
2. The active organization owner has five minutes to confirm the request. Duplicate confirmations return one job. The approved job has a five-minute inspection window.
3. The [private coordinator](../src/storage/output-inspection.ts) checks the saved job status first. Only an approved job can open. The existing signed command freezes the attempt before the operator checks storage using a separate listing credential.
4. A matching observation is recorded against the original operation. After a lost reply or restart, read the status again. An opened or completed job cannot start a second provider inspection.

| Status | Meaning |
| --- | --- |
| `requested` | Awaiting owner confirmation |
| `approved` | Authorized to open once in the original operator session |
| `opened-held` | The attempt is frozen without a saved positive observation |
| `observed-held` | Matching evidence was recorded and capacity is still held |
| `expired-held` | The request or job expired without a completed observation |

An incomplete listing, mismatched part, changed storage version or credential with write access cannot establish a match. An observation cannot prove that writes have stopped or that every byte of the object matches. An unresolved opened job or expired approved job requires independent review. No automatic retry, cancellation, publication or capacity release follows.

The rehearsal loads the [closed user inspection functions](sql/hosted-user-recovery-inspection-13d21c.sql), checks the original observation function body and replaces its unsupported 512-character repetition bound with explicit length and character checks. The correction applies only in the disposable cluster. The tests exercise the existing signer, database verification and storage inspection adapter with a temporary proof key, synthetic session claims and simulated provider responses. No live sign-in, provider or hosted deployment is exercised.

## Completed multipart uploads

The [multipart checks](../scripts/check-output-multipart.mjs) run with the two-session command. They use the existing storage claim, budget, part dispatch, observation and publication functions. Provider replies and part digests are synthetic. The existing 10 MiB upload limit still applies.

For a published multipart original, the provider session must match the stored version. The ledger must show an acknowledged start, each numbered part in order with the expected byte length and digest records, and an acknowledged finish. Missing, extra, pending or misordered operations block replacement. A legacy session matching the reservation or object also blocks cleanup.

The publisher writes its receipt after updating the reservation. A deferred check at transaction end verifies the multipart replacement against that receipt. A direct commitment without publication rolls back the retirement of the original. An unknown final part leaves the original committed at revision 2, retains both charges and blocks approval.

In the successful case, a 5,000,001-byte original had a one-byte final part. Its 10,485,760-byte replacement used two parts. The destination held 15,485,771 bytes including 10 unrelated bytes. After one simulated deletion and a read-only inventory check, the draft advanced to revision 4 and the destination retained 10,485,770 bytes. Replaying the settlement did not issue a second deletion. The applicant saw only the approved replacement.

## Renew an expired cleanup approval

The [renewal candidate](sql/d2-output-renewal-candidate.sql) runs after cleanup and recovery in the disposable database. It applies only to a staff cleanup job whose approval expired before a deletion request was issued. Renewal never changes the original approval, the target, the draft revision or the storage charge.

1. The current organization owner reviews the retired document and its draft revision. The author and applicant cannot act as the independent owner.
2. The owner confirms the exact prior decision and reservation. The database checks the live roles, storage destination and cleanup switches again. A successful confirmation appends an approval with its own identifier and five-minute window. The audit entry and decision commit together.
3. If the confirmation reply is lost, retry with the same request key and prior decision. The current receipt is returned with its original expiration. A superseded decision cannot be renewed or used to issue a deletion request.
4. The private worker must present the latest approval identifier. The original worker call cannot use a renewed approval. Neither approval permits a second dispatch. After dispatch, use [interrupted cleanup recovery](#recover-an-interrupted-cleanup).

The [renewal checks](../scripts/check-output-renewal.mjs) seed historical approval timestamps in the disposable cluster and leave the five-minute rule intact. They exercise successive expirations, owner changes, loss of access, changed targets, failed audit writes and overlapping confirmations. Two competing workers received one dispatch. An interrupted check after a renewed dispatch released the charge exactly once.

## Recover an interrupted cleanup

The [private recovery candidate](sql/d2-output-recovery-candidate.sql) separates the storage provider’s exact deletion reply from the later check for absence. The [staff coordinator](../src/storage/output-cleanup-recovery.ts) saves the reply against the original job and dispatch. The provider must first confirm the exact version and object. This checkpoint alone releases no storage. Earlier jobs have no checkpoint.

Use the two-session test command above. The [recovery checks](../scripts/check-output-recovery.mjs) use a simulated provider, synthetic identities and a new inspection client to model a restart. For the focused Node checks, run the following command from the backend checkout.

```bash
node --test tests/output-cleanup-recovery.test.ts tests/b2-cleanup.test.ts tests/output-inspection.test.ts
```

After an interruption, resolve the original dispatch from the job and writer assurance reference. Confirm that exclusive control of writes is still in effect. The reference alone cannot establish that. Use only the recovery operation. Never issue a second delete for the job.

| Durable evidence | Inventory result | Recovery outcome |
| --- | --- | --- |
| Receipt already finalized | No storage call | Return the prior result without changing the charge or revision |
| Exact deletion reply saved | No version or unfinished upload in complete listings | Release the original charge once and advance the draft once |
| No saved deletion reply | Empty listings | Report unconfirmed absence and retain the charge |
| Either pending state | Original version still present | Report its presence and retain the charge |
| Either pending state | Unexpected version, incomplete listing, unfinished upload or failed request | Retain the charge and require review |

Recovery uses a separate inventory key with listing permissions. A key with deletion permission fails the inventory check. The inspection has a 60-second window and is bound to the saved acknowledgment, so an earlier read cannot settle a later acknowledgment. The database rechecks the target, cleanup switches and deadline under lock. Once settled, repeat checks return the stored result even after approval. The existing applicant operation retains its original behavior.

The 59 PostgreSQL groups include overlapping settlement, a lost database reply and an interruption after the provider reply. Five baseline groups also passed in PGlite. Fifteen focused Node tests passed. These checks make no live calls.

## Organization quota checks

Run the [quota suite](../scripts/check-output-quota.mjs) from the backend checkout with the same PostgreSQL prerequisites. It creates its own temporary cluster.

```bash
node scripts/check-output-replacement.mjs --quota
```

The suite loads the repository’s organization meter, object registry, case and attempt reserves, enrollment checks and file admission policy. It first reproduces the old cancellation behavior in a transaction and rolls it back. An unused multipart replacement left about 80 KB reserved in the database even though its file bytes were released. The exact number depends on the stored row lengths.

The [quota candidate](sql/d2-output-quota-candidate.sql) extends the reviewed accounting functions and adds triggers for cancellation receipts and inspection requests. By default it requires inactive staff transfers and cleanup, disabled quota enforcement and empty output reservation, removal job and replacement history tables. The populated rehearsal below selects a specific starting schema inside a single transaction.

| Event | File storage | Organization database |
| --- | --- | --- |
| Unused claim cancelled | Release only the replacement | Count the receipt and audit, then return the remaining attempt reserve |
| Unknown write inspected | Retain both reservations | Charge the first request and recorded evidence against the matching attempt. Keep the unused balance reserved |
| Expired request replaced or approval renewed | No change | Require ordinary capacity for more history. An exact retry adds no charge |
| Replacement published | Retain both reservations pending cleanup | Return the unused completion reserve after publication |
| Original deletion confirmed | Release the original once | Keep the records and charge their actual size |

The suite checks the organization totals against an independent sum of UTF-8 JSON row sizes across 34 tables and the remaining case and attempt balances. It uses a reversible usage offset to test the capacity ceiling. It also checks an expired term, rollback to a savepoint, repeated approvals, a lost inspection reply, simultaneous cancellations, competing dispatch and isolation between organizations. The 15 PostgreSQL groups include setup and regression checks shared with the other runs.

## Populated upgrade rehearsal

Run the [populated checks](../scripts/check-output-upgrade.mjs) with the same local PostgreSQL prerequisites. The runner starts a fresh cluster and creates copies from closed databases in that cluster. It accepts no hosted database address.

```bash
node scripts/check-output-replacement.mjs --upgrade
```

PostgreSQL 17.12 passed 14 groups including two shared fixture checks. The two starting points use different accounting rules.

| Starting records | How the rehearsal checks them | Result |
| --- | --- | --- |
| A published multipart draft and an approved case before replacement support | Apply replacement, cleanup, recovery, renewal, inspection and quota in one transaction. Reconstruct the old row sizes by excluding the two new reservation fields and three new removal fields. | Staff and applicant views, attachment identity and both destinations’ charges survived. The new fields added database usage even where their values were null. |
| Cancellations, a dispatched attempt, an inspected unknown write and renewed cleanup approval before the quota correction | Count the two previously unmetered history tables. Match the reservation, draft, attempt, timestamps and absence of dispatch or legacy multipart activity before returning any reserve. | A verified unused cancellation returned about 80 KB. Dispatched and uncertain attempts retained their balances. File charges, approval history and cancellation retries stayed consistent. |

The migration checks the installed accounting functions, locks all 34 metered tables and compares each organization’s old usage and completion reserves with its records. Only exact matches qualify. It updates database counters and verified unused completion balances without changing storage objects or business records. The test calculates the resulting totals independently. Seven ancillary tables have empty fixture definitions so their triggers can be checked without claiming coverage of their business workflows.

An open gate, incorrect starting schema, disabled meter, one-byte discrepancy, mismatched timestamp, cross-organization link or insufficient capacity stopped the transaction. The capacity test changes the limit only in a discarded copy. A deliberate error after the updates rolled back both the schema and balances. A fresh copy of the original database matched the frozen records, function definitions, access lists and triggers. Reapplying the correction was rejected.

These copies share cluster roles. The rehearsal does not verify an independent archive restore, the full hosted schema, live account data, provider inventory or lock times at production volume. The earlier migration guards still reject active removal work, existing recovery jobs and installed inspection proof keys. Keep those guards intact. A hosted rehearsal needs an isolated restore with its actual schema and an inventory of any incompatible records before changing the installation sequence.

## Hosted policy compatibility and cold recovery

On 22 December 2026 the hosted PostgreSQL 17.12 project listed 98 migrations through version 20261220153903. The earlier rehearsal used the 13D20H organization meter. Independent storage changed that meter to look up the current allowance when usage grows. The previous candidate would reject the installed body. Using only the stored base limit would also miss independent extensions and could admit growth after coverage ends.

The [read-only comparison](sql/d2-output-hosted-preflight.sql) checks the current baseline without returning documents, keys, payment details or customer identifiers. Run this SELECT separately from the disposable scripts. The results describe the observed schema and can change after another migration.

| Hosted check | Observed result |
| --- | --- |
| Owner and access | Non-superuser administrator, six expected caller roles, 17 matching function signatures, bodies, owners, execution modes, private search paths and caller restrictions |
| Accounting and storage | All 32 expected quota triggers, three managed admission triggers and both targeted constraints present |
| Installation state | No prior replacement installation, inspection proof key, recovery history or unfinished removal detected. The checked records did not require the populated path. |
| Workflow switches | 23 expected switches. Intake, processing and attachment planning were active. All file switches were closed. |

**The hosted installation remains blocked.** The new policy path requires the exact set of 23 closed switches, the reviewed billing functions and managed admission guards. The read-only comparison did not change any switch. A separately committed closure would interrupt users. The transaction rehearsal below tests a way to keep that change private while evaluating its locking cost.

The [recovery test](../scripts/check-output-hosted.mjs) uses the same PostgreSQL prerequisites as the other disposable tests plus tar. Run it from the backend checkout.

```bash
node scripts/check-output-replacement.mjs --hosted-recovery
```

Eight groups passed on PostgreSQL 17.12. The test installs the repository’s annual coverage, storage capacity, managed admission and accounting definitions over synthetic tables. A separate bootstrap account lets the migration owner reconnect without superuser rights. Both the empty and populated scenarios use the original six guarded changes in a single transaction.

- Open switches, a renamed switch, an unexpected grant, a disabled admission trigger and missing current coverage blocked the relevant changes. An active database extension admitted growth that failed without the extension.
- A clean shutdown before each archive captures the entire local cluster, including roles. The runner checks the archive digest and extracts only its own test archives into fresh directories. It removes all copies and temporary credentials on exit.
- Restoring both checkpoints preserved the expected role memberships, permissions, constraints, metered rows and balances. The staff draft and applicant release remained visible to their intended synthetic users. Another applicant was denied.
- Restoring the original archive again and replaying the changes reproduced the upgraded snapshot. The comparison uses type names and field definitions because a failed transaction can consume internal object numbers. An extra field on the renewal type failed comparison.

No isolated hosted branch was listed. These archives cover a synthetic cluster using selected hosted definitions. A complete replay of the 98 migrations, restoration of a hosted backup, production-scale lock timing and real authentication or provider checks remain outstanding.

## Maintenance with active workflows

The [maintenance rehearsal](../scripts/check-output-maintenance.mjs) uses the PostgreSQL prerequisites above. It creates a disposable cluster, accepts no hosted connection string and exercises a submitted case with a synthetic applicant and processor. The scenario requires the original 23 switches, only intake, processing and attachment planning enabled, no output reservations or removal jobs and no enforced quotas. A different starting point requires a fresh review.

```bash
node scripts/check-output-replacement.mjs --maintenance
```

On 22 December 2026, the hosted project still listed 98 migrations. The [policy preflight](sql/d2-output-hosted-preflight.sql) and [maintenance preflight](sql/d2-output-maintenance-preflight.sql) matched the reviewed functions, including seven intake and workflow definitions. All nine targeted tables had the expected owner. No conflicting or queued relation locks were observed at that instant. The [installation state query](sql/d2-output-maintenance-state.sql) returned `original`. Only read-only comparisons ran on the hosted database.

### Transaction behavior

The local migration owner obtains all nine planned locks with `NOWAIT` before changing the switches. It repeats the baseline checks under those locks. One transaction closes just the three active switches, applies the six changes, checks the closed row, restores the three switches and compares the complete row with the original. It verifies the installed definitions, private history tables and quota triggers before commit. The original migration guards remain in place.

| Concurrent activity or failure | Observed result in PostgreSQL 17.12 |
| --- | --- |
| Staff update already underway, conflicting storage read, locked switch or identity write | Maintenance backed out before any switch changed. The other session retained its work. |
| Applicant history read during the temporary closure | The applicant saw the committed history. The migration session saw intake closed. |
| Staff command arriving during installation | PostgreSQL reported an actual lock wait. After either commit or rollback the command advanced one revision with one history entry and one audit event. A stale retry and unrelated applicant were refused. |
| Permission leak, unexpected switch, incomplete restoration or late SQL error | Both schema and settings rolled back. |
| Connection closed before commit | Reconnection showed the original schema, counters and settings. |
| Commit succeeded but the test discarded its reply | A new connection identified the upgraded state. Repeating installation failed the baseline check. |

### Interpreting an uncertain outcome

Use a new connection to the primary after the original transaction has ended. Compare migration history, switches, the maintenance preflight and the installation state together. The hosted policy preflight describes the original definitions and will show expected differences after installation. Do not use an absent response as a reason to retry.

| Observed state | Meaning |
| --- | --- |
| `original` | The eight targeted existing routines and 32 meters match. Both new history tables are absent. Confirm the migration history and complete starting checks again before considering another attempt. |
| `upgraded` | The reviewed set of 41 routines, two private history tables, 34 meters and original workflow settings match. Verify the migration record and intended access. Keep file operations disabled. |
| `review`, missing result or error | Stop and reconcile the difference. A concurrent switch lock, unexpected caller grant, replica, changed definition or different switch state can invalidate the comparison. |

All ten maintenance groups passed locally. The fingerprints cover selected catalog properties. They cannot certify an entire database or prove a recovery point. A quiet lock sample does not reserve a maintenance window. New writes can wait or time out, and the test does not measure production traffic, hosted event triggers, client deadlines or real account sessions. Keep the feature private pending isolated hosted restore, timing and access checks and a separate maintenance decision.

## Account and workflow acceptance

Run the [account checks](../scripts/check-output-accounts.mjs) as a non-root user with Node 24, the locked backend dependencies, PostgreSQL 17 with pgcrypto, and `tar`. Put `initdb` and `pg_ctl` on PATH.

```sh
node scripts/check-output-replacement.mjs --accounts
```

The runner creates a temporary PostgreSQL cluster and starts the application HTTP server on loopback. It accepts no existing database URL. A simulated identity provider recognizes five synthetic people and six sign-ins. For each procedure call the adapter opens a fresh database connection, assumes the authenticator identity and sets the authenticated role and session claims inside a transaction. Every HTTP response must disallow caching. Errors must match the expected public response.

All eleven groups passed locally with PostgreSQL 17.12 on 22 December 2026.

| Scenario | Observed result |
| --- | --- |
| Applicant creates, edits and submits an allowlisted form | Validation and revision checks rejected invalid or stale edits. Retried requests kept one draft and one receipt. |
| Maintenance rolls back, then succeeds | The applicant could read history during both attempts. The receipt, staff visibility and disabled file controls survived both outcomes. |
| Two organizations assign different roles to the same people | A shared approver could access each case only in its own organization and group. Rejecting one left the other unchanged. |
| Two staff requests start review on the same revision | PostgreSQL reported both requests waiting before the test released the lock. One succeeded and the other received HTTP 409. |
| Owner removes, limits and restores approver access | The same token lost access, regained read-only access as Viewer, then regained decision rights as Approver. |
| Approval, closure and a repeat application | The first case kept one event per transition. A new draft became possible after closure. Discarding it twice left the original receipt intact. |
| Session removal and membership revocation | One applicant sign-in stopped working while the other remained valid. Revoking staff access in one organization preserved personal access in the other. |
| Restore from a stopped cluster | Both receipts and decisions survived. The session and membership revoked before the backup stayed revoked. |

The [read-only catalog comparison](sql/d2-output-account-preflight.sql) returned 41 routines and signature `87b5f47bcce1c0edce95ba332de78f0f` on the hosted database and locally before and after the upgrade. It compares function bodies, argument and result types, owners, execution mode, volatility, settings and effective execution privileges for `authenticated`, `anon` and `service_role`. The disposable setup reproduces the existing `service_role` execute grant for the invoker wrapper `public.tw_c2_session()`. Its private callee `tw_identity.bootstrap()` remains unavailable to that role.

This comparison covers selected routines. The rehearsal uses synthetic tables and direct parameterized SQL in place of hosted PostgREST. Browser sign-in, provider session handling, full hosted restore, production timing and live file operations still require separate verification. No hosted grants or data changed.

## Recovery cutoff

The [recovery comparison](d2-output-recovery-checkpoint.md) checks the pre-upgrade database against a later observation of an isolated restore. An earlier local archive brought back revoked access and lost a receipt. The cutoff archive preserved the receipt and both revocations. Scheduled backups were unavailable on the hosted project plan. A hosted recovery point remains unverified.

## Remaining verification

The test loads the two storage identifier constraints from the [compatibility correction](sql/review-storage-identifier-compatibility-phase-49d8.sql). The historical ledger expressions failed on PostgreSQL 17.12. Verify the target schema before any rollout. The disposable test grants inspection, cancellation, request, approval and renewal access only in its temporary cluster. The standard two-session run seeds single uploads and malformed history. The separate quota run uses synthetic entitlement and destination records and the accounting triggers for the replacement workflow. It does not load the entire hosted schema or make payments. The multipart cases use the cleanup-enabled ledger guard in the fixture. The hosted retained-capacity mode remains untested.

Keep the feature private pending a complete hosted migration rehearsal, reconciliation of any pre-existing records, independent account and provider testing, legacy multipart recovery and resolution of uncertain writes or deletions. No application route, production permission or user control changed.
