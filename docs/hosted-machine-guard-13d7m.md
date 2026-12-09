# Private machine identity guard preparation — 13D7M

2026-12-09. **REVIEW DRAFT / NOT EXECUTED.** Prior 13D7L commit 14866606e40ac1d6868566308bcc67562684836c is the inert foundation draft, not an installed schema. Continue development first; routine CI and manual testing deferred. Existing Free-tier production target retained; no paid service or new project selected.

## Goals and decisions / before and after

Before: reviewed fixture claims predicate and live registry/session guard plus separate inert foundation draft. After: a staged [private guard review draft](sql/hosted-machine-identity-guard-draft.sql) derived from those exact fixture definitions and prior foundation assertions. Keep three function signatures compatible with future wrappers. Pure predicate remains security invoker; two private guards run under the dedicated non-login identity owner. The private draft deliberately has no issuer pin: the pure predicate compares the issuer with NULL, so it denies even a structurally valid token. A separately reviewed private configuration must establish the exact issuer from verified deployment metadata before any operational use; no project identifier introduced into the public draft.

## General and specific logic

- Accept only exact machine purpose, trusted request connection/role context, token role/audience/subject/session, non-anonymous account and integer token times with maximum 300-second lifetime. The private wrapper reads claims through auth.jwt(); no caller-facing RPC. The pure predicate is not a signature verifier. Signed JWT verification by the transport and trusted PostgREST context must be independently established. Raw claims function must never be exposed to browser or machine caller roles.
- Recheck live registry, account status and session association on each guard call, exclude ordinary principals; empty registry means no machine admission. Existing ordinary 3600-second token policy remains unchanged. No Auth hook or token issuance.
- Restrict new SELECT grants to four relations and 14 named columns: registry (3), Auth users (6), Auth sessions (4), canonical principals (1). Four role-specific SELECT policies; no direct writes or canonical storage operation grants. The policies permit the guard owner to read the named columns across rows, not only machine rows; narrow this further if feasible after actual hosted RLS/ownership review. Existing Auth policies and ownership are not replaced.
- Require the inert foundation state, existing RLS on identity relations and absence of proposed policy names. Use exact reviewed function owners and security modes, explicit revocations, reject extra direct ACL grantees, revoke temporary CREATE and verify no effective CREATE on inspected schemas. These checks do not prove full inherited/implicit privileges, table policy compatibility or full canonical dependency safety. Review intended installer DDL/SET ROLE capabilities and existing event triggers; do not widen privileges to make the draft pass.
- No grants to either machine caller or operation owner, no authenticator membership, no public machine wrappers, no canonical guard replacement, no active registry row. No ordinary Auth behavior changes, no UI or filename changes.

## Architecture

```mermaid
flowchart TD
 A[Existing Auth and ordinary API unchanged]
 B[Future verified machine request] -.-> W[Private machine_ok wrapper]
 W --> G[Private live claims guard]
 G --> R[Empty disabled registry]
 G --> U[Account and session validation]
 G --> P[Exclude ordinary principals]
 G --> M[Pure purpose and claims predicate]
 M --> D[Deny — issuer unconfigured]
```

## Implementation and rollback sequence

1. Review 13D7K preflight, actual Data API exposure, private issuer, installer permissions and recovery/provenance evidence. Obtain separate approval before any hosted foundation installation.
2. Verify the exact installed inert foundation state, all relevant schema/role defaults, existing Auth policies and exact columns. The draft deliberately aborts unconditionally at its review interlock and ends in ROLLBACK; not a production migration.
3. Review the dedicated guard privileges and function bodies; generate a separate approved migration only when exact target, issuer, ownership, grants and recovery are verified. Never remove interlock merely to run this draft. Preserve existing claims and ordinary API behavior.
4. Prepare rollback scoped to exactly the three new function signatures, four new policies and added grants. Retain a private pre-state ACL baseline; revoke only grants actually introduced, preserve pre-existing auth.jwt access. Remove functions with RESTRICT in dependency order (wrapper, raw guard, pure predicate). No DROP CASCADE, role removal, existing Auth policy deletion, or registry data deletion. Rollback only for verified never-activated state, after dependency and evidence review. No executable rollback produced here.
5. Next prepare separate token hook candidate and purpose-specific operation bindings; no live registration or caller grants until explicit review. Preserve ordinary email login and refresh behavior, verify actual signed machine lifetime and claim contract before enabling any identity.
6. Hosted activation remains blocked by recovery, provenance, exact exposure, complete transitive authorization, independent witness and terminal provider cessation requirements. Keep uncertain effects quarantined.

No query execution, migration, credential creation, tests or CI dispatch. No user manual change. New draft untested; source reuse does not establish production compatibility. L0 historical local pass; H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.

### 13D7N — inactive token hook preparation — 2026-12-09
See [inactive token hook review](hosted-machine-token-hook-13d7n.md). Source-derived hook draft with dedicated owner, three SELECT policies and ten named read columns; ordinary claims preserved, machine role/expiry proposal retained, explicit unconfigured issuer denies registered machine issuance. No Auth-admin schema or EXECUTE access, registration, credentials or registry rows. Official provider documentation does not establish custom role/capped expiry acceptance in actual hosted signed tokens. Unconditional review interlock and terminal ROLLBACK; not a migration, no executable rollback yet. Untested and unexecuted; no new acceptance or hosted mutation, CI/manual tests, UI/manual changes.
