# Inactive machine token hook preparation — 13D7N

2026-12-09. **REVIEW DRAFT / NOT EXECUTED OR REGISTERED.** 13D7M c7e55043235a1c1787d96c16fc63958298326caf is a guard draft, not an installed database. Existing Free-tier production target and deferred CI/manual testing policy retained.

## Goals and decisions / before and after

Before: disposable token-hook prototype and separate inactive guard draft. After: [inactive hosted hook review draft](sql/hosted-machine-token-hook-draft.sql) with dedicated non-login hook owner, three relation-specific SELECT policies and ten named read columns. No session table read grant, storage operation, public RPC or canonical replacement. No registration, issuer pin, Auth administrator invocation grant or subject creation. Existing Auth configuration, ordinary email login, refresh, global expiry, UI and filename privacy unchanged.

## Provider contract and unresolved compatibility

Supabase [Custom Access Token Hook documentation](https://supabase.com/docs/guides/auth/auth-hooks/custom-access-token-hook) retrieved for this review lists required claims and authentication methods, and its example schema enumerates anon/authenticated roles. It does not establish acceptance of our custom machine role names or the capped expiry in actual signed hosted tokens. Preserve all required claims and all unrelated fields. No live hook or issuance probe performed. The provider may reject or change the proposed role/expiry; actual hosted verification remains a hard gate. No assumption that fixture success proves provider acceptance.

## General and specific logic

- Retain the reviewed fixture signature and branch for ordinary users: pass their original claims unchanged, deny unregistered machine role claims.
- For future explicitly registered machines, require enabled registry entry, exact purpose, original authenticated role, password or refresh authentication, active confirmed non-anonymous account, absence from ordinary principals, exact pinned issuer, authenticated audience, session identifier and bounded integer timestamps.
- Proposed machine output changes only role and exp. Maximum lifetime is 300 seconds from issued-at; never extend original expiration. The session is validated again by the separate live request guard. The hook is not a signature verifier.
- The new draft intentionally sets expected issuer to NULL and explicitly denies registered machine issuance until an independently reviewed private issuer pin exists. No target identifier copied into the public draft.
- Hook owner gets read columns on registry (3), auth.users (6), tw_identity.principals (1). No direct write, session or storage permission is added. Policies allow selected columns across rows; review narrowing and actual Auth ownership/RLS before production. No changes to existing policies or defaults. Owner transfer temporarily requires schema CREATE then revokes it, with explicit final ACL and CREATE checks.
- Existing guard verification reused as bounded precondition; actual installed object/ACL/body fingerprints, role graph and installer authority must still be privately reviewed. Hook function is owner-only in this phase; no supabase_auth_admin schema USAGE or function EXECUTE granted. The draft cannot register itself.

## Architecture

```mermaid
flowchart TD
 E[Future provider hook event] -.-> H[Private hook function]
 H --> R[Registry lookup]
 R -->|Not registered| O[Original ordinary claims]
 R -->|Registered| C[Account purpose and claim checks]
 C -->|Issuer unconfigured| D[Deny issuance]
 C -. later approved pin .-> M[Machine role and capped expiry]
 M -. actual hosted signed verification .-> G[Live request guard]
```

## Specific cause, solution and staged implementation

A global Auth hook affects ordinary sign-in and refresh. Merely adding a function or changing a token claim in local SQL does not prove signed issuance, effective PostgREST role, provider compatibility or safe failure behavior. Keep definition and registration separate; verify ordinary claims parity and actual machine claims before enabling identities.

1. Complete 13D7K–M private preflight, recovery, provenance, exact API exposure, verified issuer and guard/ownership review. Do not apply earlier drafts as migrations.
2. Review inactive hook source, pre-state ACLs, event triggers, role/ownership, real provider hook contract. Generate separate approved migration only after prerequisites, retaining exact target and installer checks. Current draft aborts at its unconditional review interlock and ends in ROLLBACK.
3. Future isolated acceptance requires explicit approval for Auth-admin schema/function access and hook registration. No direct Auth-admin table grants. Preserve existing hook configuration and confirm ordinary login, refresh and denial behavior. Verify actual signed token algorithm, issuer, subject, role, session, issued-at and expiry, and effective caller role using independently reviewed methods; no capability activation.
4. Prepare explicit rollback: unregister/restore prior hook configuration first if ever registered, then separately review token/session revocation and provider cessation. For never-registered inactive objects, RESTRICT drop only the new exact function signature, three added policies and only grant deltas recorded at installation. Preserve shared/pre-existing ACLs, ordinary users and registry/evidence. No executable rollback supplied here; no cascade or blanket revocation.
5. Next prepare operation bindings and canonical compatibility without exposing new endpoints, and keep all activation gated. Unresolved independent recovery/witness, provider cessation, provenance and actual signed identity block hosted acceptance.

No CI or manual tests, query execution, live configuration change, credentials, deployment or merge. Source-derived draft is untested. User manual unchanged. L0 historical local pass; H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.

### 13D7O — inactive operation binding preparation — 2026-12-09
See [operation binding review](hosted-machine-operation-bindings-13d7o.md). Five exact fixture-derived helper definitions; eight transfer-owner read policies, 35 columns, three canonical binding dependencies, separated guard grants; no multipart ledger grants, operation wrappers, mutation grants or canonical replacements. Owner-only helper ACLs, bounded direct-data assertions, unconditional review interlock and terminal ROLLBACK. Untested/unexecuted; no executable rollback or hosted acceptance. CI/manual tests deferred. No live mutation, UI or manual change.
