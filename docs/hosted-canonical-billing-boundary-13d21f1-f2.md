# 13D21F.1–F.2 — canonical billing route and request boundary (inactive candidate)

## Goals and decisions
Reuse the canonical Cloudflare Worker and existing compatibility/storage composition. Keep the frontend direct API profile and current false paymongoCheckout capability unchanged. No production route registration, secret provisioning, provider operation or schema installation. User calls and signed provider callbacks have different authentication and body handling. Proposed routes are now an exact candidate inventory, not an active API.

## Before and after / specific cause
Before: billing adapters and signed RPCs existed but no canonical HTTP contract or request boundary connected them. Compatibility currently handles ordinary routes; canonical storage has its own gated path. After: the inactive billing route registry and independently composable edge policy define exact methods, payloads, response projections, request limits, user origin/contract rules, and an admission port. The provider path passes raw request bytes to the existing webhook authenticator, never a reserialized JSON payload. No general proxy or browser-selected provider operation.

## Route contract
| Method | Path | Body | Success projection |
| --- | --- | --- | --- |
| GET | /api/v1/billing/invoices/{lowercase UUID}/status | none | invoiceId, payableMinor, currency, status |
| POST | /api/v1/billing/checkout/create | invoiceId only | invoiceId, checkoutUrl, status |
| POST | /api/v1/billing/checkout/resume | invoiceId only | invoiceId, checkoutUrl, status |
| POST | /api/v1/billing/reconcile | invoiceId only | invoiceId, payableMinor, currency, status |
| POST | /api/v1/webhooks/paymongo | original signed provider JSON | accepted boolean |

Status values: invoice-issued, checkout-review-required, payment-unconfirmed, fulfilled. Checkout URL only after committed binding and strict verified response. Fulfilled is a historical receipt status, not an entitlement-current or payout guarantee. No provider IDs, internal evidence, secrets, raw responses or filename in user response. Existing frontend has paymongoCheckout default false and no reviewed Worker billing route; leave unchanged in this substage. Legacy custom-quote and other billing paths require explicit route inventory review before reserving the namespace in canonical dispatch. Do not indiscriminately block unrelated existing functionality.

## Architecture
```mermaid
flowchart LR
 U[Existing frontend] --> E[Exact canonical billing route]
 P[Provider callback] --> E
 E --> A[Bounded local and shared admission]
 A -->|User| V[User origin contract and UUID only]
 V --> T[Future billing transport composition]
 A -->|Provider| W[Unmodified raw body]
 W --> H[Existing webhook authenticator]
 T --> S[Closed SQL settlement and status]
 H --> S
```

## General and specific logic
- Fixed canonical API origin and exact frontend origin for user calls (CLI or no-Origin billing user calls deliberately not admitted in this candidate). No cookies or provider signature as user authentication. Require existing contract version and syntactically valid bearer JWT; canonical verification and payer ownership remain downstream transport/SQL responsibilities. No generic dispatch. GET bodyless and no query; POST only literal JSON object with one lowercase invoice UUID, rejecting duplicate fields and extra data. Limit user body to 1024 bytes, raw webhook to 262144 bytes. Reject encoded/expect/transfer-encoding framing and mismatched lengths; provider handler verifies original body, signature and its own bounds. Webhook forbids browser Origin, cookies, bearer and user contract header. No CORS for provider. User preflight only exact allowed method/headers. No-store/nosniff response projection; no arbitrary upstream headers or redirects.
- Before work require trusted Cloudflare edge IP and injected shared admission decision; absent/unavailable admission denies, limited returns 429. Local ceilings eight requests total and two webhook requests per dispatcher instance. These are review-selected application work bounds, not Cloudflare or PayMongo quotas. The port is not implemented here: global/distributed admission, preflight abuse protection and trusted edge binding validation remain release blockers. Existing per-payer SQL cooldown and immutable ledger remain the distributed operation authority; do not claim global throttling from process-local counters. Time budgets (user 90s, webhook 30s) are review-selected; an injected operation ignoring abort can outlive these budgets. Bounded outbound identity/RPC/provider transport and cancellation/lifetime review required in F.3; record-only observation semantics must not be lost. No automatic retries.
- Existing canonical Worker and compatibility dispatcher remain unchanged. The new namespace helper is only a candidate; do not mount or redirect fallback until inventory and release review. No capability or UI activation.

## Implementation sequence
1. Commit route inventory with fixed method, invoice identifier and success DTOs. Review frontend API contract and direct profile; existing paymongoCheckout defaults false.
2. Commit separate edge policy with fixed origin, CORS, framing, bounded user body, raw webhook preservation, response projection and required admission port. No real admission binding or application service registration.
3. F.3: implement shared admission/transport composition, canonical verifier and billing service wiring; review legacy route compatibility, deadline propagation and post-cancellation observation. F.4: wire existing webhook handler, review signed event shape and SQL consistency. F.5: define default-off gate and isolated test configuration; F.6: align frontend contract without enabling controls; F.7: consolidated review.
4. Acceptance cases: method/path mismatch, invalid UUID, duplicate/extra body fields, oversized/stalled/malformed input, foreign/missing Origin, wrong contract, cookies, invalid bearer/signature, unchanged signed bytes, unexpected provider response, denied admission, local ceiling, late cancellation, receipt conflict, safe no-store output. Verify authenticated payer/session in real transport and callback with independently confirmed evidence. No build/runtime SQL/CI executed here.

## UI
Retain existing Capacity & Billing environment. No user-facing behavior changes, so no user manual change. Future UI will poll local status and explicitly request reconciliation or resume. Existing frontend registry must be extended only after the route contract and release plan are reviewed.
