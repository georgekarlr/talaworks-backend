# 13D19 — managed and customer-owned file storage registration

## Goal and decision
Use the existing shared database, actual user sessions and the same private B2 transfer adapters for managed and customer-owned storage. No additional server, machine account, isolated database, infrastructure billing/usage/limit checks, backup or CI. Database allowance and file quota remain separate commercial entitlements.

## Before / after
The old offline plan required a completely empty registry and ledger, which conflicts with the disabled historical machine tombstone. The new admin-only registration operation accepts only new destination IDs, active organization/group scope, immutable fingerprint and explicitly supplied application quota/budget values. It creates a disabled destination, its mode-specific immutable physical binding and its destination budget in one transaction, while initializing the global application attempt budget only if absent and refusing a different existing value. No provider or commercial entitlement is assumed. Existing quota triggers meter the records.

Both modes use the same scoped provider adapters. New namespace preflight checks private bucket, exact account/prefix and least-privilege transfer key using the existing B2 access adapter, then checks only the existence of conflicting versions or unfinished uploads. This is a provisioning safety precondition, not a provider storage/usage check. A passed precondition does not prove exclusive writer control or safe removal. No live provider action was taken.

## Architecture
```mermaid
flowchart LR
 U[Actual user / organization] --> W[Worker]
 W --> D[Shared PostgreSQL / RLS / file quota]
 D --> M[Immutable destination binding]
 W --> B[Private managed B2 or customer-owned B2]
 A[Administrator registration] --> M
```

## Implementation steps
1. Register fixed admin operation in production; update credential-free planner to use it. It is intentionally inactive-registration only. No grants to user roles, no actual registration or credential seed.
2. Run new-namespace precondition only after destination identity and securely configured key exist. Do not pass application keys to SQL, chat or Git.
3. Connect actual selected group, confirmed file allowance and provider configuration. Maintain existing server-owned manifest and exact provider binding. Current per-runtime manifest ceiling of 32 destinations still needs a scoped selection redesign before broad rollout; no claim of unlimited tenants.
4. Integrate safe deletion/cancellation and recovery under actual user authorization. Do not activate the retained-capacity alternative by default: attempted files would remain charged and removal unavailable. No change to immutable history or deletion gates.
5. Complete entitlement and storage activation, deploy, then perform finished-product testing.

## UI
Existing managed/BYOS choices, quota cards and filename privacy remain unchanged. No user-facing function added, so manual unchanged. No build, CI, tests, post-migration verification or infrastructure usage checks. Actual bucket/group information and secrets are missing; no provider connection established, no destination rows enabled, no payments, no runtime deployment.
