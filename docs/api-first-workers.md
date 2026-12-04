# API-first Workers continuation — architecture decision and implementation plan

Status: owner direction recorded 2026-12-04; implementation candidate, not deployed. Supersedes the direct database-driver direction in D2 Workers database/runtime plans for the application runtime. Existing SQL candidates and restricted adapters remain historical/compatibility evidence until a tested replacement is available.

## Goals and decisions
- Retain existing Supabase project, Auth and HTTP Data API/RPC; Cloudflare Pages/Pages Functions, private API Workers, Cloudflare CDN, Worker-side caching, existing Hyperdrive resource if present, and Backblaze B2 private object storage. Do not add a database driver, new database, VPS or storage provider. Hyperdrive is selected as infrastructure to retain, not an HTTP proxy: its native SQL connections require a compatible driver. The API-only runtime does not send HTTP traffic through Hyperdrive; leave its configuration unused by this runtime unless a separately reviewed compatible service needs it. No new resource provisioning.
- Keep canonical identity, group permissions, case lifecycle, existing /api/v1 contracts, provider-neutral storage and UI. No broad service-role fallback, public private-schema exposure, secret logging or fake success.
- Preserve default-off attachment/cleanup activation gates and existing durable intent, receipt, transaction and idempotency invariants. No live data or production deploy in this increment.

## Before and after / cause and solution
Before: online pilot already uses Supabase HTTP APIs; restricted attachment and cleanup candidates use pinned pg, direct TLS, per-request connection and transaction-local role/claims. Pages source has a gated private Worker forwarding candidate. Cause: the restricted database adapters are coupled to a SQL wire connection, while the requested runtime is API-first; HTTP RPC calls cannot share a client SQL transaction, and Hyperdrive cannot accelerate PostgREST HTTP requests. After: compose request-scoped HTTP API transport and typed domain operations; combine each atomic mutation in a reviewed server-side RPC transaction, with caller or narrowly authorized service identity. Do not delete the old adapter until replacement parity is demonstrated. Do not change grants simply to make existing functions callable.

```
Browser -> Cloudflare CDN -> Pages static assets / Pages Functions -> private API Worker
                                              -> Auth verification -> Supabase Auth
                                              -> allowed public GET cache (optional)
                                              -> HTTPS Data API / RPC -> Postgres/RLS
                                              -> authorized file adapter -> private B2
Private scheduled cleanup Worker -> separate scoped API identity -> RPC + B2
Hyperdrive -> reserved SQL-only infrastructure (not on the HTTP path)
```

## General and specific logic
Keep routing, authentication, domain policy, RPC transport, storage and cache separately composable. Verify session and canonical principal before scoped operations. Use the existing publishable key and caller JWT for user operations; validate schema, authorization, operation and return shape. Keep endpoint/keys in environment bindings, no raw arbitrary SQL or RPC-name passthrough. Inventory each existing restricted operation, its exact grants, claims, locks, failure behavior and side effects. Map each operation to an existing authorized RPC where possible. Where absent, design a minimal reviewed transactional RPC and grant model; keep private tables private, use invoker security where feasible and scrutinize any privileged internal function for fixed search path, explicit identity/scope checks and minimum grants. If no safe API identity can preserve the restricted cleanup contract, keep the path disabled until it is resolved. No broad admin secret workaround.

Retain the existing Cloudflare CDN for static Pages assets and explicitly approved public resources or publications. Use the CDN for edge delivery and the Worker cache module for allowlisted HTTP responses; neither replaces authorization. Serve private B2 content only through an authorized delivery path with shared caching disabled. Public publication delivery requires explicit approval, a revocation/invalidation strategy and no private bucket exposure. Only explicitly public, non-personal, safe GET responses may enter a shared cache; initially allowlist stable public resources after review, use bounded TTL and environment/route/query-aware keys. No-store for authentication/challenges, membership, role checks, submissions, billing, private files, signed URLs, mutation responses and errors. Do not cache security decisions. Cache miss or outage falls back to authoritative API, not stale authorization. Cache API is data-center local; use versioning/TTL or reviewed purge strategy for public updates, not local delete as a global guarantee.

Backblaze B2 remains private; preserve existing scoped keys, immutable opaque object identities, integrity/scan/quota checks, intent before storage changes and canonical receipts. Cleanup remains separate from browser/API access. Do not return permanent public storage URLs.

## UI and documentation
Adapt the existing React/Vite environment and design system; no redesign or new filename labels. Preserve navigation, current form/dialog/button/feedback patterns and route/DTO contracts. Show existing honest loading/error/unavailable behavior; no new screen or visible workflow in this infrastructure increment. User manual unchanged while user-visible behavior is unchanged; revise only affected sections if an actual behavior change ships.

## Step-by-step
1. Inventory current gateway, Worker entrypoint, restricted attachment/cleanup SQL adapter, RPC and tests; identify each operation and transaction boundary, existing API identities and feature gates. Inspect existing project/Worker configuration read-only as authorized; verify actual deployments and bindings rather than assuming them.
2. Extract a typed request-scoped HTTP transport around fetch, existing Supabase endpoints and caller JWT; reuse current gateway where appropriate. Add test fixtures for timeout, error sanitization, no credential leaks, unknown mutation outcome and no unsafe retry.
3. Build an explicit operation-to-RPC compatibility matrix. Reuse existing RPCs; review any missing SQL/authorization change in an isolated Supabase environment with migration/advisor and cross-tenant tests. Verify atomic mutations, locking, rollback, concurrent requests, idempotency and restricted cleanup identity before activation.
4. Compose the Worker with the HTTP adapter and existing B2 adapter; no new pg/ORM dependency. Keep Pages service binding and default-off gates. Test native Worker runtime, request cancellation, multipart bounds, durable receipts, failure paths and separate cleanup invocation.
5. Review existing CDN configuration and cache rules, retain static asset delivery, and add allowlisted public GET caching as a separate module, with cache hit/miss, expiry, cross-host/environment, invalidation and no-private-cache tests. No caching on auth or private routes.
6. After parity, remove runtime pg imports/dependency and regenerate lockfile with the repository package manager; determine separately whether legacy disposable SQL test tools are retired or isolated outside the app. Run backend tests, frontend build/lint and end-to-end restricted-user tests. Verify no runtime SQL wire connections. Keep feature gates off until evidence and review.
7. Verify recovery point, rollback revision, authorized bindings and preview environment before enabling routes. Do not deploy or mutate existing live Supabase/B2/Cloudflare resources in this planning increment.

References: https://developers.cloudflare.com/hyperdrive/examples/connect-to-postgres/postgres-database-providers/supabase/ ; https://developers.cloudflare.com/workers/reference/how-the-cache-works/ ; https://supabase.com/docs/guides/api/securing-your-api ; https://supabase.com/docs/guides/database/postgres/row-level-security .
