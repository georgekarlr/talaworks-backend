# PayMongo billing and payments implementation

Selected provider: PayMongo. 2026-11-30. Private invoice and administrative settlement boundary installed in 13D20A; live payment creation and automatic settlement remain closed. TalaWorks bills only its own software, storage, capacity and negotiated services; no collection of application fees for organizations, wallet, payouts, marketplace or payment routing across other products. An authorized, eligible merchant/business representative must approve account activation and live configuration. Do not reuse another product's credentials, webhook signing secret, customer IDs, payment intents, invoices or entitlements. If a shared merchant integration is later approved, explicitly isolate product namespace, legal seller, environment, order mapping and accounting; no implicit C-Market dependency. Reuse architecture, not records or secrets.

## Annual billing release · 20 December 2026

The plan editor, saved review and receipt changes are live on Pages at frontend commit `441215b3ee12f44fdaac656f00d0d4ba63d4e9d4`. The live API runs version 35 (`c4da172e-4bfe-442c-bc8e-7b849abb6cff`). Its receiver supports [Hosted Checkout](https://docs.paymongo.com/docs/payment-channels-hosted-checkout-quick-start) and the two payment events. The rest of the API is byte-identical to version 33. A hosted notification needs a TalaWorks invoice reference and exactly one paid PHP payment to enter the inbox. For this shared merchant, validly signed checkout notifications outside the TalaWorks reference namespace receive 204 with no storage. This stops unrelated deliveries from retrying. Malformed TalaWorks references receive 422. A 204 response alone cannot prove that a payment was recorded. The inbox stores the same minimal payment outcome for either success event. The D1 lookup index and reconciliation checkpoint table are installed.

The private Worker `talaworks-annual-billing` is deployed at version `aacea91f-d056-47ea-9dc4-4f2a9e5ecb97` with no HTTP handler, public hostname, preview, credentials, service connections or active triggers. Both switches are false. The public checkout command and private settlement path below are still under review. A successful deployment does not prove merchant delivery.

## Private service and recovery

The owner submits the saved revision, price version, PHP amount in centavos and latest receipt reference to the organization’s annual checkout endpoint. A newer receipt invalidates the previous review. The API verifies the owner and reads the current review again. The existing database procedure freezes the package and prevents parallel open claims. Only a confirmed failed or unused session can be reopened. A timeout, unclear provider response or expired session needs reconciliation. Never delete the open claim to allow a second payment.

The candidate public Worker requires the existing API, public and organization approvals, the separate `TALAWORKS_ANNUAL_CHECKOUT_REVIEWED` gate and a private `TALAWORKS_ANNUAL_BILLING` service binding. Without the binding or approvals, the status response omits checkout capability and the command stays closed. The private service must expose only the owner command `annualCheckout` over the binding. Keep the parameterized database adapter, merchant configuration and settlement authority private. The database routines require a privileged execution context. The live routines require a direct administrative session. The public and private Workers must never receive those credentials. An approved isolated database service must implement `annualOperation` using the fixed statements in `annualStore`, a trusted merchant reference and committed queries. Only the private billing Worker may call it through `TALAWORKS_ANNUAL_STORE`. No arbitrary SQL or caller-selected merchant crosses that interface. No database privileges changed.

The private service reads the checkout stored for the claim directly from PayMongo and matches the session, invoice, payment ID, mode, PHP total, timestamp and refund and dispute state. A matching signed live event is required. The settlement transaction records payment and applies the annual term and allowances together. A redirect, failed notification or missing event cannot grant access. An owner status check can complete reconciliation. The private runtime depends on its dedicated payment API secret, approved merchant reference and payment methods, the trusted store and the notification inbox. The webhook secret stays on the receiver.

A scheduled invocation checks at most 20 bound claims, without creating or resuming a checkout. The journal stores a merchant-specific cursor and a seven-minute lease. Each run has a six-minute budget. Overlapping runs skip an active lease. A failed or interrupted batch keeps its previous cursor. A late writer cannot advance another run’s cursor. At the end of a sweep the cursor resets so unresolved payments are revisited. The journal counts confirmed payments and verification errors separately. Pending or expired sessions do not count as errors. A verified paid session without a signed live inbox event remains unresolved.

`TALAWORKS_RECONCILIATION_REVIEWED` controls background checks independently of the checkout flag. Merchant delivery, approved database access, the private and public bindings, and the candidate API must all be validated before checkout opens. When approved, schedule the private Worker at an interval longer than the lease. Stopping new payments should leave recovery available for previously opened sessions.

## Isolated verification

Use Node 24 with the frontend and backend repositories side by side and dependencies installed. Install the test tools in a temporary directory. Run from the backend root.

```sh
tools=$(mktemp -d)
npm install --prefix "$tools" --no-save @electric-sql/pglite@0.6.3 @tailwindcss/cli@4.3.5 playwright
export TALAWORKS_TEST_PGLITE="$tools/node_modules/@electric-sql/pglite"
node --test tests/annual-reconciliation.test.ts tests/annual-checkout.test.ts tests/annual-payment-flow.test.ts tests/order-review.test.ts tests/paymongo-webhook.test.ts tests/direct-api-policy.test.ts
node scripts/check-annual-payment-journey.mjs
export TALAWORKS_SESSION_BACKEND="$PWD"
export TALAWORKS_SESSION_PLAYWRIGHT="$tools/node_modules/playwright"
export TALAWORKS_ANNUAL_CSS="$tools/annual.css"
"$tools/node_modules/.bin/playwright" install chromium
cd ../talaworks
"$tools/node_modules/.bin/tailwindcss" -i src/index.css -o "$TALAWORKS_ANNUAL_CSS" --minify
node tests/browser/annual-billing.mjs
```

The fixture runs the annual review, claim, settlement and receipt SQL against temporary PostgreSQL with minimal supporting tables. It uses in-memory SQLite for the inbox and substitutes local identity, service and PayMongo transports. The browser intercepts external requests. This verifies application behavior without money, live secrets or a merchant account. The test includes the private command adapter and a scheduled invocation with checkout disabled. Actual provider delivery, the privileged database service and scheduled recovery still require independent verification.

## Payment notifications · 20 December 2026

The dedicated API now receives payment notifications. Checkout, reconciliation and entitlement activation remain separate. The original billing design below describes future work.

1. In PayMongo, open **Developers → Webhooks**. Edit the existing TalaWorks endpoint if there is one, or choose **Add endpoint**.
2. Enter `https://talaworks-api.ceintelly.com/api/v1/webhooks/paymongo` with no trailing slash or query string. Use `payment.paid`, `payment.failed` and `checkout_session.payment.paid` on the same endpoint.
3. Save the endpoint. Check that the Worker secret `PAYMONGO_WEBHOOK_SECRET` contains the signing secret for this exact endpoint and mode. Recreating an endpoint can require a new secret. The API secret key has a different purpose. Never enter either key in the URL or in the frontend.
4. Verify delivery in the [PayMongo dashboard](https://dashboard.paymongo.com). Expect HTTP 204 for a valid event and its exact retry. Opening the URL in a browser sends GET and returns 405. A missing, expired or invalid signature returns 401. A configuration or storage outage returns 503 so the provider can retry. For setup details see the [official webhook guide](https://docs.paymongo.com/docs/developer-tools-webhook-setup-management).

The Worker verifies the timestamp and signature over the unmodified request body. Only the three listed events with matching payment statuses are eligible. The private D1 binding `PAYMONGO_NOTIFICATIONS` keeps event and payment identifiers, mode, event type and timestamps. It never stores the raw body. Conflicting reuse of an event ID in the same mode returns 409. Paid and failed notifications never overwrite each other. Merchant-wide events do not establish that a payment belongs to TalaWorks. No invoice or subscription is updated, even for a valid paid event.

For deployment, keep the existing Worker bindings and apply [the notification schema](sql/paymongo-notifications.d1.sql) to a dedicated D1 database. Bind it as `PAYMONGO_NOTIFICATIONS` on the direct API Worker. Keep both existing API review switches enabled. Run `node --test tests/paymongo-webhook.test.ts` with Node 24. The tests sign synthetic requests using disposable credentials and use in-memory SQLite.

Production Worker version 33 was built from the previously deployed version 32 with only the webhook import, exact path dispatch and [receiver](../src/workers/paymongo-webhook.mjs) added. Six isolated tests passed. Public checks confirmed GET 405, unsigned and invalid signature POST 401, health and account options 200, and anonymous organization read 401. Successful delivery from PayMongo still needs verification.

## Goals and decisions

Keep Personal free; Organization USD $29/month, 1 included staff member, $1 per additional distinct billable staff per payer, optional TalaWorks Storage $10/decimal TB/month only when purchased. Managed organization database included; 1 decimal GB included and $1 per additional whole GB/month are approved; tax, FX, proration and invoice terms still require merchant approval. Customer-owned file storage does not incur managed file fees. Custom licensed deployment and services quoted separately; customer-supplied DB/storage not billed as TalaWorks capacity. Billing payer never gains case access. One billing account may fund explicit allocations to multiple groups without duplicate base/member count. No demo payments, fake invoices, local/offline fallback, automatic upgrades or silent charges.

Use PayMongo hosted Checkout Sessions initially for one-time activation, renewal and explicit upgrades, QR Ph as a convenient method plus account-enabled GCash, Maya, cards, online banking as appropriate. User selects payment method and confirms within provider checkout; no card number/CVC on TalaWorks servers. Monthly invoice renewal is not an automatic debit. Automatic recurring payment optional later only with explicit customer authorization, account approval, supported methods (current docs cards with vaulting and Maya), mandate lifecycle and tested subscription integration. Variable staff/capacity invoice totals remain authoritative in TalaWorks; do not force a fixed provider subscription plan to misrepresent a variable amount, or charge both invoice and recurring route for same period. No financing products in scope.

## Before and after

Before: pricing estimate and backend online foundation only, no real billing endpoints/entitlements/payment. After: server-generated quote and immutable invoice, payer-authenticated checkout, signed provider event + server reconciliation, transactionally posted payment and granted entitlement, invoice history and payment status. No grant on redirect, QR displayed, pending payment or client success flag. Reuse existing C-Market concepts: server-authoritative checkout request, single active payable attempt, verified provider receipt and distinct entitlement fulfillment/reconciliation. Existing C-Market/CPOS systems not modified. Other project implementations not copied into public repo.

## Architecture

```text
Settings & Billing (authorized payer)
 -> TalaWorks API -> pricing/quote -> invoice + attempt (durable)
                       |                 |
                       |          PayMongo adapter -> hosted checkout
                       |                 |
                       |      verified webhook / reconciliation
                       v                 v
              payment ledger + transactional fulfillment + audit
                       |
             entitlement/capacity + invoice status
```

Provider-neutral core PaymentGateway interface createCheckout/retrieveCheckout/reconcile/expire/refund (refund restricted later); PayMongo adapter server-only, portable Workers/Node implementation. Private environment config, separate test/live merchant keys and per-endpoint signing secrets, no committed credentials or browser keys for hosted checkout. Exact branded return URL allowlist, validate checkout host against official configured allowlist before redirects; no open redirects or arbitrary fetch URLs. Payment provider name can appear at checkout, but storage/database provider-neutral branding stays. No sensitive payment credentials or full event payload in normal UI/logs.

## Monetary and invoice model

USD list pricing remains; for Philippine checkout use PHP centavos as invoice/charge currency after approved fixed PHP price or explicit FX policy. Server computes amount from authoritative integer minor units and approved rate with deterministic rounding, tax/invoice/discount policy, quote expiration. Show both USD basis and locked PHP payable amount with rate/date when conversion used; never treat USD cents as PHP centavos or recalculate paid invoice on webhook. Use no floating point currency; version rate/pricing policy, invoice line items, included and extra quantities, effective period, tax/discount/total, gross paid, provider fees (incl applicable VAT), net and settlement separately. Tax invoice/receipt issuance and business registration obligations require review by authorized business/accounting representative; payment receipt not automatically a compliant tax invoice. No card surcharge by default; validate applicable rules. Refund/chargeback/overpayment and short payment enter controlled review; no blind deletion or entitlement clawback from client.

## Proposed data and APIs

Billing accounts and payer roles, contract/rate snapshots, entitlement allocations, quotes, invoices/invoice_lines, checkout_attempts, provider_events (unique provider/environment/account/event ID), payment ledger (unique provider payment ID), fulfillment receipts (unique invoice/operation), settlement/reconciliation records, refund/dispute review and audit. Immutable expected amount/currency/account/purpose/reference, tenant composite keys and RLS; private payment data not exposed to anon. Worker-only fulfillment and provider event inbox; never client DML on payments/entitlements. No service-role credential in browser. Existing online schema candidate not yet a billing migration.

Proposed /api/v1:
- GET /billing/accounts/:accountId/summary and /invoices (payer only, safe metadata, paginated)
- POST /billing/accounts/:accountId/quotes (validated quantity/plan/purpose)
- POST /billing/invoices (accept valid server quote, idempotency key; payer)
- POST /billing/invoices/:invoiceId/checkout (one active payable attempt, retry/retrieve existing)
- GET /billing/invoices/:invoiceId/status (payer; authoritative status)
- POST /billing/invoices/:invoiceId/cancel-checkout (provider-confirmed cancellation; deny when paid or processing)
- POST /webhooks/paymongo (no user session, mandatory provider signature verification)
- Restricted internal reconciliation worker (scheduled/queue) and later authorized refund/correction commands.

## Specific state and verification logic

Quote -> issued/unpaid invoice -> checkout pending -> provider processing -> verified paid -> fulfillment pending -> fulfilled; separate failed/expired/cancelled, refund/dispute and reconciliation-required states. Invoice and attempt status separate; successful payment cannot be hidden by cancelling a cart, closing browser, retry, payment return or later out-of-order failure. Stable unique invoice ref and attempt metadata; record provider checkout/intent/payment IDs after creation. Lock invoice/attempt or unique constraint before provider call; external request uncertainty must reconcile existing attempt before new checkout, do not assume provider supports any particular idempotency header. Duplicate creation/parallel requests, timeout after provider success, stale quote/price or entitlement change must not double charge. Cancellation only after provider confirms expiry/cancellation, reconcile concurrent paid result. QR expiry is not necessarily checkout expiry.

PayMongo checkout_session.payment.paid event: preserve raw bytes before parsing; verify Paymongo-Signature per current official docs (HMAC SHA256 timestamp + '.' + raw body, test/live signature field, timing-safe compare, bounded timestamp tolerance, strict malformed-header handling), match environment/merchant/account; confirm actual event shape/version and expected payment status, invoice mapping, provider IDs, amount and currency; retrieve provider record server-side when missing/uncertain, never trust metadata alone. Persist authenticated event durably and uniquely before 2xx acknowledgment, then transactional idempotent ledger posting and entitlement activation using outbox/retry; unknown or mismatched event quarantined for review, no entitlement change. Out-of-order and duplicate events safe. Reconcile pending checkout independently when callback/webhook missing; schedule bounded retry/backoff and settlement checks. No log secrets/raw financial payload. Never mark paid on success redirect; UI polls authorized status and shows processing until confirmed, then success when fulfillment posted.

Expiration/nonpayment: agreed grace and notice; restrict new capacity-growing operations only as policy permits, retain authorized read/download/export and safety/retention actions, no data purge or loss of existing records. Failed upgrade leaves old entitlement intact. No auto-renewal without valid consent; renewal invoices are not duplicate charges. Test sandbox is for developer integration verification only, not a user-accessible demo mode; live and test records isolated.

## UI / UX

Adapt existing slate/accent shared components, no new workspace. Settings & Billing: authorized payer sees plan, billable members, database/file capacity separate, upcoming period, invoices and payment history; not private cases. Guided flow: (1) review current usage/plan and proposed changes; (2) server quote and exact PHP amount with USD basis, tax and terms; (3) confirm invoice and open secure checkout; (4) return to persistent invoice status, pending/failed/retry/reconciliation/paid and fulfilled, receipt only after recorded payment. Preserve tab/route state, no blanket remount; show clear errors and no invented sample payment. For renewal Pay invoice; auto-renew option only after implemented capability and consent. BYOS no managed storage fee; no provider names for database/file storage. Update user guide only when live behavior is implemented.

## Implementation sequence and tests

1. Approve merchant/legal seller, PHP pricing/FX/tax policy, fee and refund handling, account eligibility and enabled methods, terms; no live payments or keys in repo.
2. Reviewed portable database migration and payer permissions/RLS, quote calculator/immutable invoices and capacity reservation; integer money and member dedup tests.
3. Implement provider adapter and hosted checkout/cancel/retrieve, verified raw-body webhook and durable inbox/outbox; exact origin/TLS and rate limits, queue/reconciliation.
4. Transactional entitlement fulfillment and ledger, correct period/upgrades/grace, duplicate and concurrent charge prevention; test amount/currency mismatch, wrong merchant/env, forged/expired/replayed webhook, wrong payer, non-authoritative return URL, provider outage, missed callback, pending cancellation/paid race, refund/dispute, no duplicate grants, no payment-triggered case access or deletion.
5. Wire guided frontend and invoice status, test on authorized isolated provider test environment, no demo UI; build/lint/test and RLS verification.
6. Authorized merchant representative approves production activation; test reconciliation and operational runbook, only then enable live collection. Optional recurring subscription implementation separately after activation and explicit opt-in. No deployment, charge, merchant account access or payment schema mutation in this documentation change.

## Published pricing snapshot for business planning

PayMongo pricing page checked 2026-11-30 lists standard online QR Ph 1.34%, GCash 2.23%, Maya 1.79%, domestic cards 3.125% + PHP 13.39, international cards 4.02% + PHP 13.39; prices exclusive of VAT. Confirm actual merchant contract and any taxes/other fees; treat fees as cost of sales. No guaranteed rates or live FX. Sources: https://www.paymongo.com/en/pricing ; https://docs.paymongo.com/docs/payment-channels-hosted-checkout ; https://docs.paymongo.com/docs/developer-tools-webhook-setup-management ; https://docs.paymongo.com/docs/payment-acceptance-subscriptions ; https://docs.paymongo.com/docs/account-settings-account-capabilities .
