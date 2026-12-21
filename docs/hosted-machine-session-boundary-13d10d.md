# 13D10D — canonical session boundary reuse

2026-12-10. Predecessor 3c5dcdc7c3c20d54be58d23c6c9988188ca46ff2. Existing production Supabase project. Migration acknowledged successful; no post-migration verification.

## Goals and decisions / before and after

Before: disabled guard/hook directly depended on RLS-protected managed Auth relations that installer cannot administer as their owner. After: reuse the existing private tw_identity.actor() live-session validator (already postgres-owned SECURITY DEFINER in existing canonical domain) through one new SECURITY INVOKER helper, without new privileged Auth-reading functions, direct Auth grants, policies, or managed role membership. Existing actor() retains its signature, owner and active-user checks and gains explicit deleted_at IS NULL rejection. This deliberately changes behavior for deleted accounts if they still had otherwise valid-looking records; no intended change to ordinary active-user workflow or user manual.

## General and specific logic

Read-only implementation discovery established actual actor(), Auth uid/jwt functions, existing ACLs and role ownership. actor() checks exact session and active confirmed nonanonymous account, plus rejects inactive canonical principal. Add deleted-account predicate to existing actor under exact source/owner/ACL precondition; do not add an administrator-owned security-definer workaround. Grant existing actor EXECUTE only to the non-login guard/hook owners, no direct machine role access. New invoker helper is private and executable only by those owners; exact registered enabled subject, no canonical principal, issuer/audience/role/session shape and trusted call context. Guard requires authenticator and exact machine role, current gateway claims or trusted original-machine GUC saved by private wrappers; hook requires Auth service context. Both use existing actor to check actual account/session. Validate all three JWT GUCs because this project's auth.jwt() prefers singular legacy claim; restore originals after validation and rely on subtransaction rollback on exception. Never accept a browser-supplied actor/session as machine authentication. Inner guard also checks signed claim lifetime, purpose and subject via existing predicate; helper must succeed. Hook branch preserves ordinary claims and requires same live session evidence before any future registered issuance. Hook's transaction visibility of a newly created Auth session is unresolved and may cause fail-closed issuance; not tested or registered.

Replace private guard, outer guard and hook under exact existing NOLOGIN owners via temporary installer SET and schema CREATE revoked in same atomic transaction. Hard-deny constants remain false. Machine registry empty, no Auth hook registration, authenticator membership, caller operation grants, machine accounts, credentials or storage gates enabled. No managed Auth table RLS changes. Existing actor remains an already-established privileged trust boundary; new narrowly scoped callers can set claims only internally, and must not receive public access to helper or generic GUC functions. No assertion of full operational security.

## Architecture

```mermaid
flowchart TD
 M[Private machine guard] --> S[Registered session invoker]
 H[Private unregistered token hook] --> S
 R[Private enabled-subject registry] --> S
 S --> A[Existing canonical actor validator]
 A --> L[Live account and exact session]
 M -. hard deny remains .-> D[Operations disabled]
 H -. hard deny remains .-> I[Issuance disabled]
```

## Cause and solution

Managed Auth table owner is unavailable to postgres for policy creation. Reuse existing canonical session authorization instead of weakening Auth RLS or adding broad administrator-owned bypass functions. Deleted account status is explicitly checked in existing validator. This is only the machine identity-side boundary; future ordinary actor binding, private cleanup operator checks and canonical owner permissions still need analogous integration.

## Implementation sequence

1. Establish existing canonical validator semantics and GUC precedence; reuse exact live-session boundary through private invoker (this increment).
2. Reconcile operation bindings (including ordinary actor and operator live-session checks) and exact canonical ACLs. Do not run old 13D7O/P/Q or consolidated v2 drafts unchanged: they still assume direct managed Auth reads and old privilege prerequisites.
3. Resolve existing Auth hook settings and provider-supported account provisioning/issuer visibility, register hook and enable only after canonical operations, trusted runtime and actual identity configuration are enforceable. No machine issuance before these conditions.
4. Install reconciled canonical v2 migration, durable admission, storage destination budgets, retention/restore and legacy writer exclusion; keep destructive release disabled. Activate finished product only after remaining requirements; tests and bug fixes at final checkpoint.

Migration: `talaworks_13d10d_canonical_session_boundary`. Exact submitted SQL: [sql/hosted-machine-session-boundary-13d10d.sql](sql/hosted-machine-session-boundary-13d10d.sql). Reference: https://supabase.com/docs/guides/auth/sessions . No Google Drive, CI, tests, builds, post-migration verification, credential changes, hook registration, Worker deployment, infrastructure or manual update. Remaining limitations explicitly include unknown session visibility during hook, actual Auth configuration, operation-side authorization, production resource/backup readiness and inactive storage.
