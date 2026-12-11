# Hosted deployment provenance and identity verification — 13D7A

Status: **READ-ONLY INVENTORY PARTIAL / RELEASE NOT ACCEPTED.** 2026-12-09. No deployment, configuration, database grants, schema, Auth, credentials, provider objects, or frontend changes authorized or made.

## Reviewed artifact provenance

13D7 57004d1d24d4af99fc4201538580bd7736af6667 passed Backend CI 48239308725, Workers 48239308623, SQL boundary 48239308543. Downloaded the public CI reviewed runtime artifact (16253298025, Workers run 48239308623). Archive SHA-256 matches GitHub metadata: 12b9065c5915440b9671f36a94bd8cc085690c5c7302a928afdab081aca4f0e4. Extracted worker.mjs is 159251 bytes; SHA-256 ddaeaffa5b72dd84097d7ea9f08858f53a1e2e628194122836fcc2864a5b6fb3 matches the manifest. source-commit.txt identifies the PR workflow merge revision 1feba6a57906a6c0dab12d323ab765b205f8b4e5, whose second parent is the reviewed branch head and whose tree e41083a8cdfdc44f86dbfcb32b407da860926994 matches that head. Runtime metadata declares 2026-07-30 and nodejs_compat plus enable_nodejs_http_server_modules. The artifact is API-only, not the integrated storage fixture.

## Hosted comparison

Read-only Cloudflare metadata identifies the existing canonical API target and a single version at 100% in the returned latest deployment. Script content endpoint returned a multipart response with one JavaScript module; the UTF-8 module was 152149 bytes and its calculated SHA-256 differed from the reviewed CI module. Deployment metadata was stable before/after content retrieval. This establishes that retrieved script content does not match the latest reviewed artifact; the endpoint is not proof of exact version-specific serving bytes and must not be treated as a complete deployed-release attestation. No commit reference found in the returned version annotations. Record version-specific immutable provenance and rollback artifact before release. Do not equate Cloudflare script ETag, ZIP digest and module digest.

Current settings and immutable version metadata expose different review flag states. In current settings the API, organization and acceptance review flags are true, public API and operator probe review false; no explicit _ENABLED feature flags returned. The configured acceptance expiry is already in the past; the reviewed policy would reject expired acceptance requests. This is a source-level inference, not a live behavior test because deployed module parity is missing. The returned version bindings instead include false API, public and probe review flags. Treat this discrepancy as unresolved effective configuration evidence, not a reason to toggle flags. No matching storage service/DO/B2-named binding established in returned settings. No authenticated request, sign-in, operator probe, or write trial was invoked.

## Database identity and limited catalog verification

Exact deployed SUPABASE_URL origin matched a single project reference in the available Supabase connections despite a different project display name. Healthy project metadata returned. Identity discovery complete for this configured target, not proof of every historical deployment or provider boundary. No access to business rows or credentials. SELECT-only catalog checks:

- Existing tw_identity schema and both historical restricted roles present; neither role superuser/BYPASSRLS. Neither has LOGIN or authenticator membership in the returned catalog.
- 37/37 names in the reviewed ordinary public RPC allowlist present, no overloaded name among those 37. Name presence does not establish signatures, ACLs, RLS, behavior, exposed API schema, Auth claims or runtime authorization.
- The focused historical identity audit returned eight session_user-guarded private functions and no anon/authenticated EXECUTE grant on the selected five private evidence function names. These are bounded checks; no inference about all private functions or all roles.
- Actual machine token hook/issuance, role switching, signing profile, normal Auth parity, backup and restore scope, independent witness administration, and full exact role/function privilege review remain unverified.

A first broad name-prefix count used a nonmatching prefix; the exact 37-name set derived from rpc-policy.ts is the relevant corrected evidence. No migration, SQL mutation or provider RPC invocation performed.

## Storage provider and independent witness

No connected Backblaze B2 account tool identified; plugin discovery did not return a suitable Backblaze integration. Exact bucket, privacy, key scope, version retention, administrative failure domain and terminal execution guarantees remain unavailable. Do not request raw application keys in chat, infer a bucket from an environment name, or use a broader credential as a workaround. Obtain sanitized console inventory from the authorized operator and explicit provider semantics for late accepted mutations. No new storage service selected. Further synthetic trust roots are not the current priority.

## Acceptance decision and next steps

L0 PASS locally. H1 partial: exact configured database identity and bounded catalog inventory established; deployed module mismatch, effective settings/version discrepancy and B2 boundary unresolved. H2 independent witness, H3 actual provider cessation/fencing, H4 hosted resource limits, H5 machine identity and canonical parity remain open/blocked. H6 no authorized isolated write trial; H7 release not accepted.

Before: project identity unconfirmed and deployed source parity unknown. After: target identified by exact configured reference, CI module checksum verified, retrieved deployed script content mismatch established and limited catalog inventory verified. Preserve UI, filename privacy and user manual. No production changes. Next: privately reconcile deployed-version/settings provenance and approved rollback artifact, enumerate exact expected RPC signatures and grants using catalog-only inspection, verify Auth configuration and backup availability through authorized metadata, obtain B2 operator evidence. Do not deploy the newer artifact merely to resolve the mismatch. Require separately reviewed deployment/activation decisions. Detailed live project identifiers, version identifiers, deployed digests, credential and account metadata stay outside public Git.

### 13D7B — bounded hosted RPC catalog review — 2026-12-09
13D7A passed all workflows. See [hosted RPC authorization and database boundary](hosted-rpc-authorization-13d7b.md). Source-derived SELECT-only audit confirms exact argument/return signatures, browser execution privileges and invoker/empty search_path for all 37 reviewed wrappers, no PUBLIC EXECUTE. Selected private RLS and relation/column privilege checks passed. Candidate HTTP machine identity prerequisites not established. Security advisories and Auth/backup metadata remain for review; no runtime authorization proof. Detailed live metadata stays private. H1/H5 partial only. No live mutation or UI/manual change.

### 13D7I — partial operator evidence intake — 2026-12-09
13D7H e89c9c8a006d06f37b429165799a164a94d92c69 passed Backend CI 48248482448, Workers 48248482526 and SQL 48248482519. See [operator evidence intake](hosted-operator-evidence-13d7i.md). Read-only Cloudflare history confirms one listed serving version, preceding version reference present, but source parity and effective flags unresolved. Supabase healthy metadata and 44 migration history entries returned; Auth and backup inventory unavailable. No new B2 or independent witness evidence. No gate advanced; further progress requires actual operator evidence, not synthetic milestones. No production mutation, UI/manual change or deployment.
