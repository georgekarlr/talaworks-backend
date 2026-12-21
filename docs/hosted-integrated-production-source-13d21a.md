# 13D21A — consolidated production source and closed RPC delegation

## Goals and decisions
Single shared PostgreSQL/RLS, real user sessions, existing Cloudflare Worker and private B2; no machine password, admission Durable Object, isolated database, backups, CI, provider billing or usage checks. Keep application quotas and existing API policy. No live activation or deployment in this step.

## Before / after
Before: production source exported compatibility only; the 24 fixed public RPCs were invokers with no access to their restricted-owner targets. After: production source selects the user-session serving candidate only under exact deployment-owned release and review flags and valid server-side configuration. Otherwise compatibility retains existing behavior, including denial of storage routes and storage-free capability discovery. Ordinary API dispatch is unchanged, and no storage failure falls back to another writer. The fixed RPCs now execute under the same NOLOGIN/NOBYPASSRLS owner as their private targets, not postgres or service_role. The short installer-only schema CREATE and SET ROLE membership are removed in the migration. No external EXECUTE grants; proof key table remains empty. Proof verification and real session checks remain in the private target.

## Architecture
```mermaid
flowchart LR
 A[Existing public API] --> E[Production source entry]
 E --> C[Compatibility ordinary API]
 E --> G{Reviewed release and valid config}
 G -->|Inactive| D[Storage denied]
 G -->|Activated later| W[User-session storage serving]
 W --> R[Fixed signed RPC / restricted owner]
 R --> P[Shared PostgreSQL / RLS / quotas]
 W --> B[Private B2]
```

## Deployment configuration and sequence
1. Source entrypoint: src/workers/canonical-production-entry.ts. Explicit future activation flags TALAWORKS_USER_STORAGE_RELEASE=user-session-v1 and TALAWORKS_USER_STORAGE_INTEGRATION_REVIEWED=true; do not set them yet. Existing public API, storage route, group/intake/processing/planning review flags and storage rate limiter must be configured as required by existing binding reader. Acceptance and probe flags must be false for public storage. Existing auth config remains.
2. Server-only transfer credential arrays TALAWORKS_CANONICAL_MANAGED_DESTINATIONS and TALAWORKS_CANONICAL_BYOS_DESTINATIONS; exact non-secret fingerprint manifest TALAWORKS_CANONICAL_DESTINATION_MANIFEST; review object TALAWORKS_CANONICAL_STORAGE_REVIEW. Distinct nonzero 32-byte intent and proof secrets TALAWORKS_CANONICAL_INTENT_KEY and TALAWORKS_USER_STORAGE_PROOF_KEY. Provision through trusted secret tooling, never chat/repository. No credential values created or collected. Existing manifest maximum 32 destinations remains an application scope constraint; broad rollout requires per-request destination resolution.
3. Finish secure proof key installation and exact authenticated RPC grants, confirm allowed domain prerequisites, real destination bindings and enrollment, lifecycle/retention/removal recovery transport, payment settlement and configuration. The new source release flags are necessary but not sufficient proof of readiness; leave off until those prerequisites and activation decisions are complete.
4. Package integrated backend and frontend only at approved deployment checkpoint; deploy and perform finished-product testing and fixes. No separate build, CI, postchecks or actual provider action in this phase.

## UI
Existing design and capability discovery retained. No new user-facing feature or manual change. SQL and source runtime remain untested, including JWT/GUC context, restricted-role execution, actual Cloudflare bridge, paid enforcement and provider evidence. No live storage, checkout, deletion, payment or production Worker deployment.
