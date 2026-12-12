# D3 historical SQL dependency inventory and transaction boundary review

## Goals and decisions
Recover the historical schema sequence from the existing disposable PostgreSQL runner, identify the known hosted candidates and exact source pins, and correct the manual D3 runner's handling of external transaction boundaries. Separate a source inventory from an executable migration manifest. Preserve the actual historical SQL, existing closed gates, role/ACL checks, manual-only verification policy, application UI and user manual. No new bootstrap roles, registry records, credentials, migration or deployment.

## Cause / before and after
The earlier manual D3 harness pinned only its ten-file suffix and required an explicitly reviewed historical prefix. The older repository runner already enumerates 100 steps including 59 schema/bootstrap entries and 41 regression scripts, but stops before the later hosted canonical/accounting chain. Its synthetic Auth fixture was not accepted by the new harness's path policy. The hosted canonical, user-session and quota files commonly start with SET LOCAL and do not contain an outer transaction; sending each to psql without a transaction would not preserve the local settings and could fail at LOCK TABLE or leave partial effects. Conversely, wrapping files which already own their transaction would not supply the intended transaction boundary. The original quota baseline expects 38 tables and is an explicit alternative to the D3-aware 55-table baseline.

After: the non-executable inventory records 116 unique source-pinned paths in eight groups, including the existing schema-only relative sequence and the existing mandatory tail. The inventory records 15 externally transactional source pins, including the existing Auth fixture, and 101 self-managed candidate files. The runner verifies the external pins, recognizes that one exact fixture path, passes --single-transaction only for those 15 known inputs, and rejects the original 13D17 quota baseline path and new unreviewed files starting with SET LOCAL. The prior manifest format remains unchanged. This is a narrow source-specific check, not a general SQL parser or approved flattened execution plan.

## Inventory and relative order
Source inventory: [historical schema dependency inventory](d3-historical-schema-dependency-inventory.json). It has a distinct format, executable false and complete false (dependency closure remains unverified); inventoryComplete true denotes that this selected 116-file source inventory has been populated. The runner's strict manifest parser rejects the inventory itself. Do not flatten its groups to manufacture an approved manifest.

| Group | Files | Disposition |
|---|---:|---|
| Legacy schema prefix | 59 | Relative order extracted from the existing runner; omit its regression scripts from schema installation |
| Restricted runtime prerequisites | 2 | Placement/ACL compatibility unresolved |
| Canonical ledger 13D10G-L | 6 | Empty closed registry and exact historical role grants required |
| User-session proof 13D16A-C | 3 | Independently reviewed disabled registry transition required |
| D3 quota and held index | 2 | Use D3 alternative, not original 13D17; verify exact placement |
| Closed user-session followups | 3 | Historical ACL dependencies and placement unresolved |
| Hosted D3 middle | 31 | Proposed relative order from prior notes and entry guards; verify all dependencies |
| Mandatory tail | 10 | Existing harness pins and order retained |

## Specific unresolved prerequisites
- The synthetic tests/sql/auth-fixture.sql creates only anon and authenticated roles and minimal auth users/sessions/functions. It is not Supabase Auth, does not establish the hosted role/extension environment and is not sufficient for the canonical ledger. Review the actual compatible PostgreSQL major version (historical pg_auth_members inherit_option/set_option checks require a compatible catalog), extensions schema/pgcrypto, role ownership and grants. Do not synthesize permissive functions, loosen catalog predicates or connect to a hosted database.
- 13D10G locks tw_attachment_http_private.registry and expects it empty, all enabled flags false, no operational login and empty canonical attachment state. 13D10H/I require exact historical membership of tw_attachment_http_owner granted to postgres by supabase_admin with admin option but without inherit/set options; 13D10K has analogous cleanup/guard owner constraints. The corresponding hosted foundation source and exact role-transition sequence were not established by this review. Locate and reconcile the original source; do not create fake registry/roles to satisfy those predicates or activate machine authentication.
- 13D16A/B require exactly one disabled transfer-purpose registry row, no authenticator membership in machine transfer/cleanup roles, no machine-claim hook permission and pgcrypto in extensions. This is not the empty registry prerequisite of 13D10G-L. A real reviewed historical transition is necessary; never invent a machine identity, seed an arbitrary disabled row or grant a hook to pass guards. Independently verify issuer/session assumptions.
- D3-aware quota expects exactly 55 ordinary postgres-owned RLS tables with no FORCE RLS. The original quota expects 38. Retain the D3 alternative exclusively for this chain; do not apply the old 13D17 meter or blindly replay its historical accounting successors. Review ordering of user-session 13D21A-C and D3 reserve candidates against their actual function/table and ACL prerequisites. The source grouping is not a full DAG.
- All subsequent reserve, identity, dispatch, generation, publication, signed transport, binding, multipart, recovery, retirement and metadata serving candidates must be checked against the actual pre-state catalog and transaction semantics. In particular preserve the recovery operation view dependency introduced before attachment retirement, signed dispatcher updates and all inactive constraints. No skipped steps.

## Architecture
```mermaid
flowchart TD
 A[Existing 59-file schema sequence] --> B[Missing hosted bootstrap and closed role reconciliation]
 B --> C[Canonical ledger with empty registry]
 C --> D[Reviewed disabled registry transition]
 D --> E[User-session proof and closed wrappers]
 E --> F[D3-aware quota and hosted candidates]
 F --> G[Ten-file pinned tail]
 I[116-file non-executable inventory] -. source pins and relative ordering .-> A
 I -. source pins .-> G
 G --> V[Future disposable PostgreSQL probe]
```
The graph is a dependency sketch, not an approved complete order.

## Step-by-step continuation
1. Obtain a complete checkout and recover the original hosted foundation and historical transition sources from reviewed history or explicitly provided archival SQL. Compare their exact blobs and determine which are historical alternatives rather than cumulative migrations. Review the 59-file base sequence against the intended hosted pre-state; legacy regression scripts are separate fixture tests, not schema installation steps.
2. Reconcile an exact synthetic, closed Supabase-compatible bootstrap for a disposable environment. Establish role/catalog/extension ownership and historical registry transition semantics without real identities, credentials or active authentication. Keep real provider and production access absent. Explicitly review any test-only compatibility fixtures. Identify externally transactional new inputs and update the source-specific pin inventory only after review.
3. Establish full explicit dependency order, with D3-aware quota alternative and every precondition satisfied naturally. Produce a separate version-1 runner manifest containing path/blobSha for all approved steps; do not pass the inventory JSON or simply concatenate its groups. Do not bypass a failed invariant. Check full bytes and manifest preflight.
4. Run both Python test suites, then execute the approved manifest inside the secret-free local unprivileged Linux PostgreSQL environment via the existing manual runner and its rollback-only closed-writer probe. Fix actual execution errors and compare installed catalogs/ownership/ACLs, accounting and row bytes. Add populated synthetic fixtures and two-session transaction tests only after the closed chain succeeds. No production connection or remote project creation.
5. Complete supported-runtime build/CI and independent provider/authority/journal proofs before acceptance, evidence ingestion, settlement or fencing activation. Preserve the manual-only CI policy and all disabled flags.

## Actual verification
Recovered all 59 schema/bootstrap paths from the existing 100-step runner sequence (source blob dc4cd41584dffebdc5b45d9b56af63906e246bdd). Fetched source identities for 116 distinct selected candidates directly from GitHub; the final inventory has valid 40-character source hashes, unique paths and eight groups. Inspected first/last transaction statements and verified the 15 external files have no standalone explicit BEGIN/COMMIT/ROLLBACK lines; this source inspection is not a parser. Compared all 15 external pins and 10 tail pins with the updated runner. The existing 12 harness tests and 8 new cases passed (20/20) using locally reconstructed files with exact original and resulting Git blob hashes matched to the branch. New tests cover pin mismatch, self-managed and rollback-only behavior, unreviewed leading SET LOCAL, incompatible quota baseline, exact Auth fixture path/pin, inventory rejection, pin counts and mocked command arguments. Python compilation passed. PostgreSQL binaries and full checkout still unavailable; git ls-remote failed DNS. No SQL execution or full dependency closure, actual quota/ACL/concurrency proof, full repository CI/build, provider verification or live authority. Eleven backend capability flags and frontend hard-off review guard remain false. No UI or user manual changes. Stage 8 remains partial.
