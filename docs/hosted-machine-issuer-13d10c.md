# 13D10C — pinned issuer and restricted registry eligibility (partial)

2026-12-10. Predecessor 5bd75c112c2123379b0329b4bb35b10cdd74daeb. Existing Supabase production project. Migration acknowledged successful; no post-migration verification.

## Goals and decisions / before and after

Before: disabled private guard/hook with no issuer and only hook registry read. After: actual configured Supabase issuer pinned in pure predicate, inner guard and hook; both inner guard and registered-subject issuance branch remain explicitly false, and outer guard unchanged. Private guard owner may read registry, guard/hook owners may select only canonical principal IDs matching registered machine subjects. No new ordinary user fields, no principal mutation, no external caller grants, no Auth schema/policy changes, no machine account/registry subject, no hook registration, no authenticator membership, no token issuance. Existing API-only serving, UI and manual unchanged.

## Specific discovered blocker

Read-only implementation metadata: Auth users/sessions have RLS enabled, owner supabase_auth_admin; postgres has SELECT grant option but is not superuser and cannot SET ROLE to or inherit the Auth owner. It has BYPASSRLS, but the dedicated guard/hook owners do not. Column grants alone cannot establish their live Auth rows, and proposed Auth policies require table owner authority. Do not promote a guard to postgres-owned BYPASSRLS, grant broad administrative access, weaken Auth RLS or forge sessions. Need a supported owner-authorized mechanism or deliberately reviewed alternative live-session boundary. Actual Auth hook configuration and account provisioning also unavailable in this step. No assumption that registering hook or enabling issuer is safe.

## General and specific logic

Use existing owner-separated contracts, actual pinned issuer from Worker project URL and machine token client. Add private registry read policy and canonical principal SELECT(id) policy restricted to matching subject in registry. Empty registry implies no principal rows visible under the new policy. Temporary installer SET and schema CREATE are transaction scoped; replace exact existing functions under their existing owners, restore membership baseline and reject unexpected ownership/ACL. No external execute grants. Disabled outer guard remains unchanged. No new Auth-table reads; actual operational guards remain denied. Hook ordinary-subject pass-through logic still not registered or tested.

## Architecture

```mermaid
flowchart TD
 R[Empty private registry] --> P[Registered principal ID eligibility]
 P --> G[Private guard and hook]
 S[Pinned Supabase issuer] --> G
 A[Auth users and sessions] -. owner-authorized access unresolved .-> G
 G --> D[Machine access and issuance disabled]
```

## Cause and solution

Issuer pin and registry eligibility are missing; establish only these permissions without touching managed Auth-table policies. Actual Auth live-session access is a concrete platform ownership blocker, not a reason to weaken RLS or enable operational grants.

## Implementation sequence

1. Install exact issuer and registered-subject-only principal eligibility access (acknowledged).
2. Resolve managed Auth ownership/authorized live-session access and actual hook configuration. No machine credentials or registration until enforceable.
3. Prepare canonical operation permission foundation and reconcile consolidated v2 with actual D2 schema and legacy functions; no destructive release. Establish durable admission, destination budgets and restore/retention controls.
4. Only activate production after prerequisites resolved, then finished-product testing and bug fixes.

Migration: `talaworks_13d10c_disabled_issuer_and_registry_eligibility`. Exact accepted SQL: [sql/hosted-machine-issuer-13d10c.sql](sql/hosted-machine-issuer-13d10c.sql). No Google Drive, CI, tests, builds, post-install verification, credentials, hook registration, Worker deployment or user manual change. Partial phase, no claim of restricted issuance completion.
