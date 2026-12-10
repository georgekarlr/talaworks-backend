# 13D16A — simplified organization / user / storage boundary

2026-12-10. Owner chose Supabase Auth for actual users, RLS, and no password-based machine account. Free-tier only. Before: dormant machine-token and single global admission design. After: source entrypoint delegates exclusively to the existing storage-disabled compatibility boundary, with the old activation path removed from that entrypoint; a private user-session proof foundation replaces the intended machine-login trust mechanism. Existing deployed Worker is unchanged.

## Decisions and logic
- Organizations: existing memberships and group policies; no new role for each organization. Users: existing Supabase Auth, verified live sessions and RLS. Storage: private B2, existing attachment ledger, per-resource rules, quotas and immutable dispatch evidence. No unrestricted service-role credential.
- Ordinary user operations remain user-scoped. Storage RPCs requiring a trusted server action must be fixed-operation wrappers; they receive the real user's bearer token and a short-lived backend HMAC proof over exact UTF-8 operation arguments. The private verifier checks live user identity, current session, non-machine principal, fixed operation, expiry and one-time nonce, returns the signed envelope, and must run atomically with the actual operation. Wrappers must derive actor/session from the envelope, validate exact payload fields and preserve membership, RLS, provider and reservation checks. RLS alone cannot authenticate provider evidence. A dedicated 32-byte signing key is a server-only secret, not an Auth user/password; no key seeded or disclosed here.
- Existing transfer identity remains a disabled immutable tombstone; no Auth account deleted. Do not install the machine hook or secrets. The existing private Durable Object stays unbound; replace the global request lock with destination/organization-scoped coordination and database atomic platform capacity limits. No speculative removal of live data or new infrastructure.
- No user-facing change, filenames remain hidden, existing UI styling retained, user manual unchanged. No CI, tests, builds, post-migration verification, billing check or paid resource.

## Architecture
```mermaid
flowchart TD
 U[User and organization] --> W[Cloudflare API / actual user session]
 W --> R[Supabase RLS and fixed user-scoped RPC]
 W --> B[Private Backblaze]
 W -. future signed storage proof .-> R
 W -. future scoped admission .-> D[Partitioned coordination]
 R --> L[Existing canonical storage ledger and capacity]
```

## Cause and specific solution
Password login and a shared one-request authority add latency and serialize unrelated tenants. Replace machine tokens with short-lived session-bound server proof only for backend storage calls; leave user permissions with RLS and preserve evidence/ledger invariants. Do not replace auth with custom SQLite. Partition coordination, bound total platform capacity, retain uncertainty only for affected scope. No throughput or free-tier performance guarantee.

## Implementation sequence
1. Retire old serving composition in source and install closed proof foundation (this increment).
2. Implement fixed-operation user-session RPCs and narrow privileged storage evidence transitions; adapt existing machine-specific guards and RLS policies without bypass or fake actor context. Consume proof and mutate in the same transaction. Existing private routines remain inactive until adapted.
3. Wire real user token through runtime, sign validated backend payloads, remove machine login/auth hook configuration dependency, provision one dedicated signer secret securely in Worker and database only after wrapper design complete. No secret in repository/chat.
4. Replace singleton admission with bounded partitioned coordination, preserving global DB budget and one-use provider dispatch. Resolve any quarantine recovery mechanism before activation.
5. Configure actual B2 credentials, destination scopes/budgets, retention/removal policy, then deploy integrated user-scoped runtime and activate approved capabilities. Retire unused machine account via supported Auth administration while retaining its database exclusion tombstone; do not delete initialized authority history.
6. Update existing user manual only for actual behavior changes. Finished-product testing and bug fixes at agreed checkpoint.

The installed proof verifier has no external execute grant, no public wrapper and no seeded key. It is not an operational storage path. Existing storage features remain disabled. This is an initial concrete implementation, not completed authentication replacement or deployment.
