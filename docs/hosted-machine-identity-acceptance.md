# Hosted machine identity acceptance record — review candidate

Status: **NOT ACCEPTED / activation prohibited**. This is an operator/developer acceptance document, not a user manual or provisioning script. The disposable SQL fixtures cannot be applied to the hosted database.

## Goals and decision

Retain the existing project and ordinary user Auth. Use independent transfer and cleanup machine subjects, narrow fixed RPC roles, short provider-signed JWTs, live registry/session authorization, and server-only credentials. Do not use a service-role/secret API key or shared JWT signing secret as a substitute. The existing restricted TLS implementation remains unchanged. No new environment or new user-facing design.

## Architecture

```mermaid
flowchart TD
  A[Existing application API] --> B[Request-scoped machine client]
  B --> C[Supabase Auth token issuance]
  C --> D[Verify pinned claims and JWKS]
  D --> E[Fixed RPC for selected purpose]
  E --> F[Live machine registry and session guard]
  F --> G[Canonical D2 domain]
  B --> H[Existing private B2 coordinator]
```

## Acceptance sequence

| Stage | Required evidence | State |
| --- | --- | --- |
| 1. Read-only inventory | Existing hook configuration, JWT signing algorithm and public JWKS, Auth rate limits, session policy, project API exposed schemas, existing role/ACL inventory. Record only non-secret metadata. | Open |
| 2. Review production-specific migration | Review actual role/owner/RLS compatibility; preserve existing hook and ordinary token behavior, default deny all new roles, independent cleanup gates, no private schema exposed. Produce rollback and exact privileges review; security advisors before activation. | Open |
| 3. Issuance capability | Operator-approved isolated machine subjects, no application principal, verify actual hosted password and refresh responses issue exact custom role and <=300s JWT without changing global expiry; confirm ES256/RS256 JWKS and current session. No browser exposure or privileged fallback. | Open |
| 4. HTTP role and denial proof | Verify PostgREST role switching with actual tokens, both purpose probes, wrong-purpose and ordinary-user denial, disabled registry and revoked session denial, unknown RPC denial; prove no direct table access. | Open |
| 5. Ordinary Auth parity | Compare normal sign-in/refresh/sign-out/registration behavior and claims before/after any reviewed hook change. Existing hook composition must be reviewed rather than overwritten. | Open |
| 6. Token lifecycle and load | Measure bootstrap rate, session accumulation, concurrent refresh, token/JWKS errors, provider rate limiting, cold starts, revocation and session cleanup. Select a bounded issuance strategy before live traffic. Request-scoped password bootstrap is a testable baseline, not a production-scale decision. No global rate limit relaxation to make tests pass. | Open |
| 7. Deployment and secrets | Explicit operator approval, secure secret bindings for distinct machine credentials, no token/password logs or build artifacts, review gates false, no public routes. | Open |
| 8. Consolidated acceptance | Actual hosted machine evidence, restricted routes, private B2 end-to-end integrity, cleanup/recovery and rollback, ordinary application parity; enable only after approval. | Open |

## General and specific logic

Before: injected token provider and disposable hook tests, with Node verification. After 12B: a CI-only workerd harness exercises real fetch and WebCrypto using signed synthetic tokens, both roles and request-scoped single flight. Production entrypoint and artifact remain unchanged. Actual hosted issuance is still unknown. Worker I/O must not be shared across request invocations; refresh credentials rotate and uncertain responses cannot be retried with the old credential. No provider API mutation or user data used in CI.

## Failure and rollback controls

If signing profile, custom roles, expiry, ordinary user behavior or rate/session controls cannot meet the contract, stop activation and retain the restricted SQL path or keep attachment functionality disabled pending an explicit architecture decision. Do not weaken the registry checks or grant broader privileges. For any approved hosted trial, disable machine registry and feature gates first when rolling back; revoke dedicated sessions and credentials, restore the reviewed prior Auth hook/settings, confirm ordinary Auth parity and preserve pending cleanup/accounting evidence. No real credentials or session identifiers in this record.

References: [Custom access-token hooks](https://supabase.com/docs/guides/auth/auth-hooks/custom-access-token-hook), [User sessions](https://supabase.com/docs/guides/auth/sessions), [JWT signing keys](https://supabase.com/docs/guides/auth/signing-keys), [Worker request context errors](https://developers.cloudflare.com/workers/observability/errors/).

### 13D7A — deployed provenance and exact configured database identity — 2026-12-09
13D7 57004d1d24d4af99fc4201538580bd7736af6667 passed Backend CI 48239308725, Workers 48239308623 and SQL 48239308543. See [hosted provenance review](hosted-provenance-13d7a.md). Reviewed CI archive/module checksum and PR merge tree verified. Retrieved hosted script module differs from reviewed artifact; version-specific serving parity and effective flag discrepancy unresolved. Configured Supabase reference matched exactly one project, bounded SELECT-only catalog audit found all 37 reviewed public RPC names and existing restricted roles; no authorization/behavior proof. B2 account access unavailable through discovered connectors; operator metadata required. H1 remains partial, H2–H7 not accepted. No live mutation, credentials, UI/manual or deployment change.

### 13D7B — bounded hosted RPC catalog review — 2026-12-09
13D7A passed all workflows. See [hosted RPC authorization and database boundary](hosted-rpc-authorization-13d7b.md). Source-derived SELECT-only audit confirms exact argument/return signatures, browser execution privileges and invoker/empty search_path for all 37 reviewed wrappers, no PUBLIC EXECUTE. Selected private RLS and relation/column privilege checks passed. Candidate HTTP machine identity prerequisites not established. Security advisories and Auth/backup metadata remain for review; no runtime authorization proof. Detailed live metadata stays private. H1/H5 partial only. No live mutation or UI/manual change.

### 13D7C — advisory classification and machine identity preparation — 2026-12-09
13D7B 086b44f3be3e48f82121d890abffeff4f22319ea passed Backend CI 48243804006, Workers 48243803956 and SQL 48243803986. See [hosted advisory classification and machine identity preparation](hosted-machine-migration-review-13d7c.md). Read-only evidence distinguishes private RLS/no-policy findings, one event-trigger helper underlying two warnings, and Auth password protection warning. Source-derived 39 machine signatures (29 transfer, 10 cleanup), 38 direct dependencies, 37 present; candidate predicate absent. Direct dependency SECURITY DEFINER and transitive authorization/ownership need review. Staged migration/rollback requirements only; no live mutation, no migration execution, no advisory remediation or UI/manual change. H1/H5 partial, H2–H7 not accepted.

### 13D7D — bounded transitive dependency and ownership review — 2026-12-09
13D7C 0226a521fd9f8373c94fe5c0cc92fbb373cc0745 passed all workflows. See [transitive authorization review](hosted-machine-dependency-review-13d7d.md). SELECT-only candidate graph from exact roots, catalog edges and qualified lexical references (not complete semantic closure); 109 reachable, 102 definer, four indirect session_user text matches. Four canonical fixture guard replacements require production-specific review. Separate purpose-owner proposal, narrow shared identity guard and exact migration preconditions/regression requirements; no actual ownership transfer or new grants. No production mutation, UI/manual change or deployment. H1/H5 partial, other gates unresolved.

### 13D7E — disposable purpose-separated machine owner candidate — 2026-12-09
13D7D 879ea31b5f230db5d100e721103c45f529754177 passed Backend CI 48245655571, Workers 48245655526 and SQL 48245655578. Add guarded fixture-only overlay after all operation fixtures: retain original owner as transfer owner, move nine cleanup operations and exact canonical EXECUTE grants to cleanup-only owner, move machine validation to shared identity owner, move token hook to separate Auth issuance owner. Narrow identity reads and policies; transfer retains existing actor-binding reads and nested lifecycle guard access. No changes to canonical function owners or public wrapper signatures/ACLs; no new authenticator membership or hook registration. New catalog and role-denial regression precedes existing cleanup, multipart, staff, lifecycle, real-domain and ordinary-token-hook regressions in disposable CI. This reduces direct owner grant overlap, not a complete transitive privilege proof: canonical privileged owners, request-local context trust, exact hosted policy/ownership, signed issuance and remote recovery gates remain unresolved. Overlay is not production SQL. CI pending; next validate, then expand exact per-signature grant matrix and negative tests as needed. No live mutation, UI/manual change, credentials, or deployment.

### 13D7F — exact machine privilege matrix — 2026-12-09
13D7E d6372096c46ade4885e99d79281649c509163d16 passed Backend CI 48246272889, Workers 48246272828 and SQL 48246272948. Fixed source-derived matrix covers 39 public signatures, 45 private functions (37 operation functions plus eight helpers), 38 direct dependencies. Checks exact presence, unexpected overloads, security mode and private owner, effective role EXECUTE, schema USAGE for allowed entries, no PUBLIC or unexpected grant options, no machine role memberships or owner reachability. Local auth.jwt mock is explicit exception to PUBLIC denial, not hosted parity. Rollback-only injection detects PUBLIC, cross-purpose grant, owner membership, raw guard grant and grant option drift. Existing ownership and operation regression suite remains; no production grants/roles/schema/credentials/UI/manual changes. Canonical transitive ownership and signed hosted context remain open. CI pending. Next validate matrix and add exact column-level and schema privilege checks, disabled installation preconditions. No production migration or activation.

### 13D7G — exact direct data privileges and disabled installation preconditions — 2026-12-09
13D7F 17945a80066c0e032c2dbb47da25a8128e56e3f9 passed Backend CI 48246876955, Workers 48246876935 and SQL 48246876913. Add fixed 16 role/relation read-policy expectations over nine relations, covering six machine roles plus Auth admin, actual columns, effective direct relation/sequence grants, schema USAGE/create/delegation, expected RLS read policies and unexpected applicable policies. Validate empty registry, disabled default on synthetic insertion, all initial fixture gates off and no authenticator membership in machine caller roles. Ten rollback-only drift cases: table grant, column grant/write, schema CREATE, modified/extra policy, disabled RLS, registry, gate, membership. Existing function matrix/domain regressions preserved. This is a disposable fixture precondition, NOT a hosted migration or requirement to turn off existing ordinary user gates; limited schema scope, direct grants not transitive privilege proof, no actual Auth configuration verification. CI pending; next confirm CI then consolidate preconditions and stop at management-plane/provider evidence gaps before production migration. No live mutation, credentials, UI/manual change or deployment.

### 13D7H — consolidated machine identity acceptance and operator handoff — 2026-12-09
13D7G 0965127be283be7b84192353b43c7ea21e019bb0 passed Backend CI 48247855388, Workers 48247855398, SQL 48247855464. Verified actual SQL log markers for purpose-separated ownership, exact 122-signature matrix, exact direct data matrix and disabled installation, synthetic token hook and existing domain regressions. See [consolidated machine readiness and operator evidence checklist](hosted-machine-readiness-13d7h.md). L0 local pass only; H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted. No new hosted inspection or live mutation in this increment. Next evidence intake, not automatic provisioning or further synthetic layers. Missing management-plane/Auth/backup, serving provenance, independent witness and provider cessation evidence remain hard blockers. UI/manual unchanged.

### 13D7J — partial operator management configuration evidence — 2026-12-09
13D7I 202881d9e89ed77d034caa74338cd4b3be10367b passed Backend CI 48249974091, Workers 48249974070 and SQL 48249974042. See [hosted management configuration evidence](hosted-management-configuration-13d7j.md). Correct-target dashboard Auth hook/session/signing baseline inspected; asymmetric signing algorithm matches candidate verifier, actual issuance untested. Operator prefers Free-tier direct production and confirms no available backups; verified recovery remains a prerequisite, not waived by deployment preference. Data API summary differs from effective SQL EXECUTE counts; inspected catalog settings do not resolve exposed-schema list. Expanded dashboard selections needed. No hosted changes, no UI/manual change, no new acceptance gate.

### 13D7K — production migration preflight preparation — 2026-12-09
See [preflight preparation](hosted-machine-preflight-13d7k.md) and [SELECT-only review query](sql/hosted-machine-migration-preflight.sql). Consolidates ordinary RPC contracts, existing dependencies and guard signatures, expected columns, candidate object collision checks, direct private relation privileges, bounded function snapshot digest and default ACL inventory. Mandatory manual evidence remains explicit and migration_ready is always false. New query unexecuted/untested; operator deferred routine CI and manual testing. No new hosted observation or gate acceptance; Data API selections, recovery, provenance, witness and cessation remain unresolved. No live mutation, UI/manual change or deployment.

### 13D7L — inert machine identity foundation preparation — 2026-12-09
See [disabled foundation review](hosted-machine-foundation-13d7l.md). New forward and empty-foundation rollback SQL drafts define six restricted roles and private empty RLS registry with disabled default, no machine grants/subjects/functions/Auth changes. Both contain an unconditional review interlock and terminal ROLLBACK; not migrations. Explicit scoped ACL/membership assertions and RESTRICT-only rollback design, never-activated condition, no data recovery claim. New drafts unexecuted/untested per deferred testing workflow. H1/H5 partial, H2–H4 open/blocked, H6 unauthorized, H7 not accepted. No live mutation or UI/manual change.

### 13D7M — private machine identity guard preparation — 2026-12-09
See [private guard review](hosted-machine-guard-13d7m.md). Staged review draft derives the three existing predicate/guard signatures, uses dedicated guard owner, four role-specific read policies and 14 column read grants, preserves the inert registry and leaves issuer deliberately unconfigured (deny). No machine caller or operation owner EXECUTE grants, Auth hook registration, canonical changes or active identities. Unconditional review interlock and terminal ROLLBACK; not a migration. Scope of read policies and actual hosted grants/DDL authority require review; no executable rollback yet. Draft untested and unexecuted; no CI or manual tests dispatched, live mutation or UI/manual change. All hosted blockers remain.
