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


## Implementation checkpoint — F.4 inactive source candidate

The pre-implementation review above is retained for history. Implemented on this review branch:
- Provider-only serving factory, with existing exact billing edge, per-location IP limiter (separate key namespace), raw signed event authentication, independent shared provider admission **after** authenticated strict event projection, and the existing one-call settlement ingress. User F.3 dispatcher is unchanged and the canonical entrypoint does not mount either new route here.
- Distinct provider admission HMAC key and domain, separate closed private configuration/nonce/window tables, RLS and revoked privileges. No key/budget seeds, grants, migration or live invocation. The private config requires an explicit reviewed starts-per-minute budget between 1 and 120; 120 is a candidate schema ceiling, not an approved production value or provider/platform limit. Fixed database-clock minute buckets are not rolling limits or distributed in-flight leases. Invalid signatures cannot consume the shared lane; valid duplicates/denials consume admission nonce storage. Separate tables/counters do not guarantee physical database resource isolation. Review nonce cleanup capacity, legitimate retry fairness, edge binding and lock contention before F.5.
- Request-owned exact RPC wrappers allow one invocation each for provider admission and settlement, fixed origin/path/method and only publishable key/JSON headers, bounded response, no redirects/encoding, no automatic retry. Local limiter deadline 2s; shared admission 5s within existing 20s ingress and 30s edge budgets. Abort or missing receipt remains unconfirmed, not proof of rollback or remote cessation.
- Strict F.4 event policy requires explicit disputed=false and empty refunds array. Legacy standalone authenticator default remains unchanged. Provider samples show these fields on payment.paid but do not establish that every checkout_session.payment.paid representation guarantees them; missing evidence intentionally refuses settlement. This is a conservative candidate policy and may cause legitimate delivery retries until approved schema and recovery policies exist.
- Local/global rate denial returns 429; provider ingress returns only accepted boolean for projected replies (early edge errors keep existing error DTO). Successful acknowledgement still requires exact matching SQL receipt. No provider payload or credentials in user-facing response.
- Ten synthetic tests added for original signed bytes, strict evidence/signatures, local/shared admission, route/header isolation, unexpected receipt/response, repeat delivery, key separation, size/stale-signature and cancellation. These tests are committed but not executed; repeated delivery mock does not prove SQL idempotency. SQL concurrency/privilege and real provider/test-mode acceptance remain unverified.

References reviewed: https://docs.paymongo.com/docs/developer-tools-webhooks-events ; https://docs.paymongo.com/docs/developer-tools-retry-logic (non-2xx or timeout causes finite retries, up to 12; do not rely on eventual delivery) ; https://supabase.com/docs/guides/database/functions . Supabase changelog markdown was inaccessible. No live merchant requests.

Verification limitation: current GitHub Actions workflows are manually triggered; no workflow dispatch action is available in this session, and the local container could not resolve the GitHub host to clone the exact review branch (local Node 22.16.0 is also below repo minimum 22.18). Source/commit readback only. Do not advance to F.5 until focused tests, full backend/Worker and disposable SQL review evidence is available, including actual provider delivery schema and explicit missing-evidence recovery policy. The F.4 factory uses the existing live-event projection only with synthetic inputs; no approved isolated test-mode settlement path yet. Review independent admission/ingress/user billing key separation together at canonical mounting.

No new infrastructure, production route, configuration, provider credential, UI or user manual changes. Preserve existing Capacity & Billing design.


## F.4 verification checkpoint — focused offline tests and disposable SQL review preparation

At source head 7ab35a38245af52131f47b6b89fe3662621d2b0e, executed the ten committed provider-serving regression tests in a local offline Node 22.16.0 type-stripping harness: 10 passed, 0 failed, 0 skipped, 0 cancelled. Git blob hashes matched for the seven complete tested source modules and test file:
- billing-provider-serving cdd0d9516e1498c5e7e30ff4553147efcec15990
- billing-edge-policy 244edf957aff25a9ffdb5004afd71e5cd3c6390f
- payment-webhook-ingress 691be5beda7f8e08b7a22ad3f0731730d019350d
- paymongo-paid-event 6a73a09e939e71ffd8469e9088157caebae0bf42
- billing-routes beca9cea378576b6dfb8afa94b38771c72e85d62
- storage-response 2e97aedf6a4e7b0eb953c83716d3a950e4b41564
- machine-json-response abf83000f2012f2df60104335dda754be1478955
- billing-provider-serving tests b48e9290768efd3ddee13c2abe9b9cf4ca786c48

The harness replaced the two unrelated transitive module trees with the exact source exports used here (API_ORIGIN and ApiError), not full gateway/direct API modules. No provider/DB requests; RPCs are synthetic. This is narrow local runtime evidence, not supported-version full repository CI, Worker execution, or SQL settlement/idempotency verification. Clone failed due to DNS, local Node is below package minimum 22.18, no PostgreSQL server executable and no accessible workflow-dispatch action.

Added a fresh Unix-socket-only PostgreSQL runner, sequential admission fixture and separate job in the existing manually triggered Backend CI (no trigger or deploy changes). The test fixture checks revoked privileges and RLS, wrong session/role, valid signed admission, same-minute denial, both allowed/denied nonce replay, expired/future proof, cross-purpose HMAC and invalid signature, exact counter state, and rollback of fixture-only grant/key. It creates a disposable database with synthetic roles and key; never uses live Supabase. The runner syntax check passed locally, with committed blob hash matched; SQL and CI job are not executed. This sequential test does not establish concurrent cross-isolate behavior, lock-wait expiry, resource/nonce-cleanup capacity, or settlement idempotency. Review proof lifetime at lock contention and database statement/lock timeout before release. No change to runtime candidate, production schema or grants.

Next: manually run Backend CI against api-first-workers-plan and Workers review; collect actual SQL fixture output, add concurrent and lock/expiry tests, resolve provider schema/evidence and isolated test-mode settlement policy. Keep F.5 pending until these gates are reviewed. No frontend or user guide change.
