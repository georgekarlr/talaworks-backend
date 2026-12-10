# 13D21F.4 — provider webhook composition review (pre-implementation)

## Goals and decisions
Continue from F.3 at 67411dd3c2f6862fa516511417dd67743ab5bcdd. Reuse the existing canonical Worker, exact billing edge, standalone payment ingress, Supabase HTTP RPC and atomic receipt/entitlement ledger. Keep all production gates off. This checkpoint is a design/source review, not an implementation, merchant activation, migration or acceptance result. No new infrastructure or UI.

## Specific causes and proposed solutions
- F.3 serving dispatch rejects all non-user billing routes; its admission function rejects provider work and its webhook port returns 503. The F.2 edge already recognizes POST /api/v1/webhooks/paymongo and preserves raw bytes. Compose a distinct provider-only server port with the existing ingress; keep user and provider authentication, secrets and transports separate. Do not weaken the user route checks or add generic fallback.
- F.3 global SQL admits only status and operation lanes. Introduce a separate bounded provider admission contract, with a separate HMAC domain and reviewed private proof/nonce boundary, not a user lane or unverified browser/IP identity. Review provider delivery behavior, shared quota and denial-of-service consequences before choosing a numerical budget. A local limiter is not a global concurrency lease. Missing or ambiguous admission fails closed; no automatic retries. No grants or key installation.
- Existing ingress authenticates raw signed bytes, signs a redacted event envelope using the separate payment ingress key, and makes one exact tw_payment_confirmed_event_v4 RPC call. Compose a request-owned RPC transport restricted to configured Supabase origin, POST, exact path, publishable key, expected JSON body, no caller JWT/cookies, no redirects and bounded response/timeout. Preserve the original request signal and hard lifetime, reject unexpected acknowledgement, and treat remote outcome uncertainty as unconfirmed rather than rerunning settlement.
- The event authenticator rejects explicit disputes and nonempty refunds but permits absent fields; E.3 read-back recovery explicitly requires verified refund/dispute evidence. This is a documented evidence-policy discrepancy, not proof of an exploitable deployed route. Confirm authoritative provider event and read-back contracts and review the acceptance policy before enabling callbacks; never infer absence from missing evidence. Do not silently reinterpret paid as payout or refund-free guarantee.
- A signed event may be valid yet conflict with an existing binding or receipt. Keep the closed SQL transaction authoritative for merchant, amount, currency, reference, checkout, payment, event identity and entitlement; exact acknowledged replay must not add quota. A failed/unknown response does not prove rollback. Do not create checkout sessions in the callback.

## Before and after
Before: user-only inactive F.3 composition; standalone ingress not connected to the canonical billing serving candidate; global start admission has no provider lane. After the proposed implementation: one exact provider route handled by an independent bounded server composition, with explicit shared admission, raw signature validation, exact settlement RPC and projected accepted boolean. Both compositions remain unmounted until F.5 release review. No change to capability flags.

## Architecture
```mermaid
flowchart LR
  P[PayMongo callback] --> E[Exact billing edge]
  E --> A[Provider-only admission]
  A --> V[Existing raw signature authenticator]
  V --> H[Redacted signed evidence]
  H --> R[Exact closed settlement RPC]
  R --> L[Atomic receipt and entitlement]
  U[Existing user billing] --> S[F.3 user composition]
  S --> L
```

## Step-by-step implementation and acceptance
1. Review provider event schema, timestamp and retry contract; resolve the missing refund/dispute evidence policy and admission ordering/fairness. Keep live/test separation explicit; no merchant access during source review.
2. Add a composable provider admission adapter and review-only SQL candidate with explicit role/privilege isolation, bounded nonce retention, replay rejection and no payment data in the admission lane. Verify that provider pressure cannot exhaust user status/operation budgets. Select limits from reviewed delivery and resource evidence, not guessed platform limits.
3. Compose the existing ingress with a provider-only exact transport. Keep user composition intact. Reject malformed framing, wrong host/method, browser Origin, user bearer, cookies, oversized/stalled bodies, invalid signatures and unapproved event type. Do not reserialize signed input.
4. Add isolated regressions: original byte fidelity; duplicate/invalid signature fields and stale timestamp; wrong environment, missing evidence, identity/amount mismatch; no settlement on rejected input or denied admission; one exact RPC on accepted input; wrong path/headers, redirect, oversized response, timeout, cancellation and unknown acknowledgement; no CORS or raw evidence leakage. Verify exact replay and concurrent receipt/entitlement behavior in disposable SQL fixtures. Test lane separation and denied/unavailable shared admission.
5. Run focused tests, TypeScript/build, Backend CI, Workers review and SQL review in a non-deploying context. F.3 head had no returned push or pull_request workflow runs in the current review; no green result inferred. Do not advance release status until actual evidence is available.
6. F.5 reviews canonical mounting and legacy namespace inventory, default-off gates, trusted edge configuration, provider/test credentials and rollback; F.6 aligns frontend route/DTO and F.7 consolidates acceptance. No production activation in F.4.

## UI and manual
Adapt the existing Capacity & Billing UI in later frontend integration, retaining current styling, payer-scoped explicit actions and neutral local invoice status. No webhook controls, raw provider evidence, credentials or filenames in the application. No user-facing behavior changes at this checkpoint; leave the user guide unchanged.

## Open blockers
Provider schema and retry policy, refund/dispute evidence, provider admission policy and limits, isolated test-mode configuration, merchant/price authorization, canonical mounting, dependency reproducibility and consolidated browser/security acceptance. No code, SQL, credentials, configuration, provider request, test execution, deployment or user manual change in this review checkpoint.
