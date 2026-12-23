# 13D21F.3 — canonical user billing composition (inactive candidate)

## Goals and decisions
Compose the existing exact billing edge, canonical verifiedTransferActor and E.5 request-owned billing service inside a separate server factory. Retain the existing Worker, Supabase HTTP Data API and SQL invoice/receipt/entitlement ledger; no new server, machine identity, Durable Object or database. No canonical entrypoint change, provider operation, grants, key provisioning, migration or live activation. Webhook requests are explicitly unavailable in this substage.

## Cause and before/after
Before: F.2 defined the exact route boundary and an admission port but no actual billing-service or shared-admission implementation. After: a server-only composition pins the request token, action, project, approved merchant configuration and bounded outbound transports. The existing gateway verifies native Tala identity and canonical session; the existing user billing transport handles invoice status, checkout creation/resume and reconciliation through the seven exact signed RPCs. SQL ownership checks, immutable claims, provider observation, payment receipts and exact entitlements remain authoritative. The shared admission candidate uses a separate HMAC domain with the existing private billing proof key, no new credential, and fixed anonymous-role RPC that cannot read or settle payments.

## Architecture
```mermaid
flowchart LR
 U[Future frontend] --> E[Exact billing edge]
 E --> L[Cloudflare location-local limiter]
 L --> G[Closed signed PostgreSQL global start admission]
 G --> I[Canonical real-user verifier]
 I --> T[Existing billing user transport]
 T --> R[Action-scoped SQL RPC]
 T --> P[Action-scoped provider transport]
 R --> D[Invoice and receipt ledger]
 P --> T
```

## General and specific logic
- F.2 request validation remains unchanged. Compose only user routes in F.3; provider callbacks are denied until F.4. Edge IP comes from trusted Cloudflare header, not client forwarding headers; a future reviewed release binding must enforce dedicated direct hostname and validated rate-limiter binding.
- Location-local limiter precedes global SQL admission. Cloudflare Rate Limiting binding is eventually consistent and local to a location, not an exact global counter (https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/). The closed SQL candidate limits global starts in two fixed database-clock minute buckets: 120 status and 30 create/resume/reconcile combined per minute. These are selected application review values, not platform or provider limits. Near a minute boundary bursts may span two windows; this is not a rolling limit or strict distributed concurrency lease. Existing per-payer 60s cooldown and immutable operation ledger remain. Limit denial returns false after committed nonce consumption; uncertainty or unavailable edge/database fails closed. No IP, actor, invoice, provider ID or payment data in global admission. Separate HMAC domain, 30s expiry and shared private nonce ledger prevent cross-purpose/replay; no SQL execute grant. The pre-auth global budget is intentionally conservative, can be exhausted by distributed invalid user traffic, and needs authenticated/fairness and denial-of-service review before release. Preflight currently bypasses admission; bounded preflight protection and nonce cleanup capacity remain review items.
- The composition reuses canonical gateway with only /auth/v1/user GET and tw_c2_session POST, exact real bearer token and publishable key. Restrict each billing action to its own fixed RPC subset. Status cannot contact provider. Server transport restricts provider host/method and permits only one create and one retrieval for create, or one retrieval for resume/reconcile. No arbitrary proxy, redirects, compressed responses, unbounded response or retry. Each operation uses bounded response collection, abort race, 12 outbound calls per user request and independent hard scope lifetime of 100s (selected review bounds, not platform limits). No logging provider payload or credential. Provider GET identity remains enforced by existing adapter; this layer restricts allowed paths and service composition, not a separate cryptographic binding to the checkout ID.
- For an already returned known checkout ID, record-only observation may continue briefly after client cancellation under a bounded separate signal while the request scope is alive. Other outbound work is denied after cancellation. A late or lost response, revoked JWT or expired scope can still leave a held claim; no promise that observation always commits. No new create or binding on unknown result. A successful local abort is not proof remote work stopped. Retain per-payer and invoice ledger holds.
- SQL is a review candidate only, dependent on E.4. All table access and public RPC EXECUTE revoked. The anonymous server admission wrapper uses a fixed security-definer boundary with empty search_path and HMAC check, not a service-role key. Review SQL privileges and advisor output in isolated acceptance. Supabase current function guidance: https://supabase.com/docs/guides/database/functions ; changelog markdown inaccessible at review.

## Implementation sequence and acceptance
1. Review global admission SQL candidate with E.4 and E.5; no installation. Test concurrent cross-isolate starts, separate lane counters, minute-boundary burst, expired/replayed proof, missing key and unknown commit. Review denial-of-service and preflight fairness; no global provider lane in F.3.
2. Compose user dispatcher and restrict canonical gateway, RPC and provider transport. Test route-specific exact methods/paths/headers, token mismatch, wrong project, status without provider, no redirect, cancellation after known ID, oversized response, timeout, lost acknowledgement, scope closure and maximum calls. Runtime/build/SQL tests are deferred under current review checkpoint.
3. F.4: compose provider webhook path separately with authenticated raw body and a reviewed provider admission policy; do not reuse user JWT. F.5: review canonical mounting, legacy billing path inventory, release configuration, key isolation, explicit default-off gates and isolated test fixtures. F.6: align frontend route/profile and status DTO; F.7: consolidated source review. No provider access, deployment or production mutation.
4. Existing UI and user manual unchanged. When enabled after acceptance, preserve Capacity & Billing design, explicit payer actions and local status polling. No filenames or raw provider evidence in UI.

## Remaining limitations
No canonical mount, real admission binding, provider lane, runtime tests, database installation or merchant access. Global start-rate candidate does not guarantee global in-flight execution concurrency. Provider schema, refund/dispute verification, lost-ID recovery, session/term policies, isolated test-mode integration and authorized merchant/price policy remain blockers. No production release in this phase.
