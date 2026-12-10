# 13D11A — restricted machine subject isolation (inactive)

2026-12-10. Supabase acknowledged migration successful; predecessor bb60917fe9110e6d3887cc211a6ccdb9e122a4c7. No separate post-migration verification.

## Goals and decisions / before and after

Before: disabled hook and guards, empty registry, ordinary bootstrap could create a principal for a future registered subject if an ordinary JWT existed. After: registered subjects excluded from ordinary actor sessions and bootstrap; registry identity is immutable and tombstoned, enabled writes deliberately denied, canonical principal INSERT/ID-update rejects a registered machine subject. No new Auth user, password, refresh token, secret, hook registration, issuer activation, authenticator membership, external RPC grant, storage policy/budget seed or feature flag. No UI/filename/privacy change; existing manual unchanged.

## General and specific logic

Preserve exact deployed actor() signature, privileged owner and existing verified account/session predicates (including deleted account rejection). A registered subject is excluded unless enabled and in the exact matching machine role context or trusted Auth hook context with expected issuer, audience and subject. These exceptions are only for the existing private session validator and do not authorize operations; hard-denied machine guard and hook remain unchanged. Bootstrap independently denies all registered subjects even in a machine context. Principal trigger rejects registered IDs without adding a new SECURITY DEFINER path; actual principal table owner and ordinary bootstrap writer are postgres. Registry triggers reject deletion/truncation, identity/purpose changes, enabling a row and registering an existing principal. Registration requires read committed and serializes against principal inserts with a table lock. Future provisioning must lock registry and principals in a fixed order and ensure exact non-overlap, even against nonstandard isolation/privileged administration. Guard/hook also reject any principal overlap, so an unexpected overlap fails closed. No assertion of protection for unrelated schemas or administrative DDL/restore. No credential or identity created.

## Actual platform blocker

Connected Supabase actions expose database migrations/queries and documentation, not Auth user creation, Auth configuration GET/PATCH or secure credential handoff. Current hosted hook configuration therefore remains unknown; never overwrite existing ordinary-user Auth settings or create Auth records by direct SQL. Supabase documents a custom access-token hook that runs before issuance, requires specific claims and uses the Auth service role; exact session-row visibility during initial token issuance still unresolved in this deployment. Current hook is not callable by supabase_auth_admin, registry remains empty and all issuance flags stay false. The official changelog URL was inaccessible; current Auth hook documentation was retrieved. Do not expose service-role keys or passwords in repository/chat/logs or use user-editable metadata as authority.

## Architecture

```mermaid
flowchart TD
 U[Ordinary Auth user] --> A[Existing live actor validator]
 A --> B[Canonical bootstrap]
 R[Private immutable machine registry] --> F[Subject exclusion]
 F --> A
 F --> B
 F --> P[Canonical principal insert fence]
 R --> H[Unregistered machine hook]
 H -. disabled .-> M[Machine issuance]
```

## Specific cause and solution

A machine subject and ordinary principal must not overlap, including stale tokens minted before hook registration. Enforce exclusion at existing actor and bootstrap and add identity fences, without creating identities or weakening Auth RLS. Actual management API capability is missing; do not simulate Auth provisioning via database writes.

## Implementation sequence

1. Install subject isolation, tombstones and disabled registration interlock (this increment).
2. Use a supported administrative Auth management surface to inspect current hook settings and configure an isolated, reviewed hook preserving ordinary claims. Prepare separately scoped machine accounts and secure credentials without signing in before disabled registration; explicit operational decisions and supported secure provisioning are required. No direct Auth table writes. Resolve hook session visibility; retain live session authorization on every machine operation.
3. Establish actual private durable admission, destination inventory/exclusive credentials, budget and retained-mode acknowledgment, resource/restore limits, and reconcile runtime prerequisites. Only then deliberately lift registry/guard interlocks and grant exact purpose-specific RPCs; no destructive cleanup.
4. Register production Worker, activate frontend capabilities and update manual for actual changed workflow. Finished-product testing and bug fixes as requested.

Reference: https://supabase.com/docs/guides/auth/auth-hooks/custom-access-token-hook and https://supabase.com/docs/guides/auth/auth-hooks . Exact applied SQL: docs/sql/hosted-machine-subject-isolation-13d11a.sql. No Google Drive, CI, builds, tests, post-install verification, credential changes or Worker deployment. Partial provisioning phase; actual identity provisioning blocked.
