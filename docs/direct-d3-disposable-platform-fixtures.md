# D3 disposable PG17 compatibility and disabled registry fixture review

## Goals and decisions
Prepare narrowly scoped synthetic prerequisites for the recovered historical hosted SQL, with separate read-only role compatibility checks and a synthetic disabled tombstone fixture. Preserve all original hosted migration bytes and closed application guards. Require PostgreSQL 17 for this historical review. Keep the existing manual-only policy, application interface and user manual unchanged. No production Auth administration, role changes, credential provisioning, deployment or live database access.

## Cause / before and after
The minimal existing Auth test fixture does not supply the hosted role names, auth.users.deleted_at, Auth relation ownership or pgcrypto extension location used by later historical candidates. The archived 13D10A–F and 13D11A sources have exact role, ACL and catalog assumptions; the operator-specific 13D15C registration cannot be replayed as a migration. Prepare three additional self-managed disposable SQL fixtures and enforce their precise relative placement and bytes in the existing runner. Do not fabricate the historical grantor memberships or infer that a synthetic local cluster reproduces the hosted platform.

## General and specific logic
- Platform prelude follows the existing empty minimal Auth fixture, before the legacy identity schema. Require the fresh disposable PG17 review context, no earlier domain/private schema or extensions schema, and empty Auth data. Introduce the four missing platform role names as NOLOGIN, NOINHERIT, unprivileged roles without memberships, passwords or hook registration; add deleted_at, assign the two synthetic Auth relations to the synthetic auth owner, install pgcrypto in the private extensions schema. Preserve the existing synthetic Auth functions, not a real Auth server. The fixture models only specific schema prerequisites; it is not an emulation of Supabase roles, authentication, RLS or effective hosted permissions.
- Read-only baseline probe between original 13D10A and 13D10B requires exactly the historical four owner-role grantor memberships described by the archived source, an empty registry and disabled gates. A mismatch stops review. No GRANT, REVOKE, catalog rewrite or change of role is performed to manufacture that result. A generic initdb superuser is not equivalent to the historical managed installer; expect that this compatibility condition may block execution. Actual PG17 catalog behavior has not been observed here.
- Synthetic tombstone fixture after installed 13D11A, before original 13D16A, requires an empty synthetic Auth and principal/identity state, empty registry, disabled gates, no operational login/hook/machine-role access, and exact enabled historical fence trigger identities and types. In a bounded transaction, insert one fixed synthetic UUID and reserved example.invalid address in the local minimal Auth table and one disabled transfer registry row. No external account, session, password or credential. Test that the existing fence rejects activation, deletion and ordinary-principal insertion using exact expected error classes/messages; unrelated failure is not a successful assertion. Verify the disabled row remains and no principal was inserted. SQL candidate is unexecuted. Synthetic row creation is test-only, not a migration for production.
- All three fixtures require the runner's disposable review marker, PG17, local scratch data-directory shape, postgres context and no TCP listening. The marker is an accidental-use guard, not cryptographic attestation or a replacement for secret-free operating-system isolation. The runner still creates its own scratch cluster, accepts no DSN, verifies local data-directory and listen-address settings, now also verifies server_version_num and marker, and rejects wrong versions before applying files. Exact fixture bytes are pinned independently of manifest-supplied hashes. If any of the three fixtures is included, require all three and all specified relative boundary files in order. No changes to the 22 historical external-transaction pins or ten-file mandatory tail. The checks are placement/integrity checks, not a full SQL dependency validator.
- Keep all 123 historical sources in the non-executable inventory and record the three new synthetic fixtures separately. No complete executable manifest has been approved. Existing three closed storage candidates and backend/frontend hard-off capabilities remain unchanged.

## Architecture
```mermaid
flowchart TD
 A[Fresh isolated PG17 cluster] --> B[Minimal Auth fixture]
 B --> C[Synthetic platform prelude]
 C --> D[Reviewed legacy schema and original 13D10A]
 D --> E[Read-only historical role probe]
 E -->|Mismatch| X[Stop; do not change grants]
 E -->|Matches| F[Remaining reviewed historical candidates]
 F --> G[13D11A subject isolation]
 G --> H[Synthetic disabled registry fixture]
 H --> I[13D16A and remaining reviewed D3 sequence]
 I --> J[Closed database probe]
```
This diagram describes required relative boundaries, not a proven installation order.

## Step-by-step continuation
1. Obtain a complete checkout and an approved, secret-free, disposable Linux PostgreSQL 17 environment with pgcrypto available; no existing database or production secrets. Run Python harness tests and review exact fixture and historical pins.
2. Resolve the historical managed installer and grantor model with a genuine compatible isolated role environment. Establish whether the archived 13D10A-generated memberships meet the exact 13D10B–F predicates naturally. Keep the new read-only probe; do not grant elevated memberships simply to obtain a pass. If the historical conditions cannot be reproduced, document a separately reviewed compatibility approach before proceeding.
3. Reconcile legacy schema, ACLs, role/extension ownership and all later candidate dependencies. Create an explicit reviewed version-1 execution manifest only after the missing prerequisites are understood. Include synthetic fixtures at their specified boundaries, never use the non-executable source inventory as an installation manifest.
4. Execute the manual isolated runner. Inspect the first actual SQL failure and retain every inactive guard; correct the source or fixture through review, not by skipping the failed step. Verify the actual synthetic tombstone assertions, closed-table probe and canonical accounting. Then add populated quota cases, multi-session locking and concurrency tests.
5. Complete full supported-runtime builds/CI, actual independent authority/journal and provider terminal evidence verification before any acceptance, ingestion or activation review.

## Verification and limitations
Ran 29/29 local Python tests with zero failures, including seven new cases (five fixture pin/relative order checks and two mocked server version/marker rejection checks). Python compilation passed. The prior runner and two existing test file hashes matched the repository before editing. Readback verified exact local hashes for the three SQL fixtures, updated runner and two changed/new test files. The inventory records 123 unique historical SQL sources plus three separate synthetic candidates; executable=false. Source readback confirms all 11 backend capability definitions false and frontend hard-false guard. The SQL has not been parsed or executed by a real PostgreSQL server; the exact historical grantor match, Auth ownership and extensions behavior, fence assertions, dependency closure, actual quota and concurrency remain unverified. PostgreSQL server binaries and a complete local checkout remain unavailable. No full TypeScript/build/CI rerun, production access, migration, provider call, deployment, merge, new infrastructure or user-facing/manual change. Stage 8 remains partial.
