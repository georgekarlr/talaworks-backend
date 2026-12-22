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

The test uses synthetic roles, bindings, provider evidence and cleanup confirmation. It loads the repository's draft, verification, readiness, release, applicant listing and charge-retention functions. It exercises a single transfer and checks the applicant sees only the replacement after approval. It does not certify a deployed service login, live object deletion, multipart publication or the full hosted quota stack.

## Run from the backend checkout

For the in-memory tests, use Node 24 and PGlite 0.6.4. The package can be installed separately and selected with `TALAWORKS_TEST_PGLITE`.

```bash
node scripts/check-output-replacement.mjs
```

For two sessions, install the backend dependencies and put PostgreSQL 17 tools including `initdb` and `pg_ctl` on PATH. Run as a non-root user. This mode needs no PGlite package. It starts a new temporary cluster on loopback and removes it on exit.

```bash
node scripts/check-output-replacement.mjs --concurrency
```

Five groups passed in PGlite and PostgreSQL 17.12. They cover private access, reservation and quota checks, stale or expired work, unsupported cleanup and verified publication through release. PostgreSQL also passed four overlapping transaction checks. The second session waited on an observed database lock for each race. Competing keys produced one reservation, identical retries shared a receipt, a rollback allowed the waiting writer to proceed and duplicate completion advanced the draft once.

## Remaining storage dependency

The [existing charge guard](sql/hosted-atomic-removal-finalization-13d20f.sql) permits finalization of attempted applicant removals. Staff outputs tracked by the current storage ledger still retain their charges. The candidate rejects those originals before reserving space. Multipart originals also remain unavailable pending separate worker verification. Only eligible single-upload originals outside these ledgers exercised the full replacement path.

Keep the feature private until staff cleanup has an authorized finalizer with verified absence, replay protection and quota checks. Then repeat the tests with independent accounts and the actual storage integration before enabling any user action.
