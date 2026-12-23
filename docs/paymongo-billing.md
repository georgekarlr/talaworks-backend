# PayMongo billing and payments implementation

TalaWorks uses PayMongo for its own software, storage, capacity and negotiated services. Keep every product's seller, order references, merchant configuration, accounting and access records separate on a shared account. Never route third-party payments or reuse another product's webhook credentials or invoices.

## Annual billing release · 20 December 2026

Customer checkout is closed. Owners can edit and review the plan and see receipts in the billing interface. Verified annual payments for existing bound claims can settle automatically. The monitor cannot open a checkout, retry a charge or collect money.

API version `c6ccb4c2-cf2a-4f9e-b9d2-de5bd4ad0b55` uses the original version 37 handler, notification receiver and internal reader. It connects to the private Worker `talaworks-annual-billing` version `9ca0721d-409a-4b8c-b329-9da4d467fb0e`. That Worker has no public hostname, preview or HTTP handler. It uses a restricted Hyperdrive login. Neither Worker has database administrator credentials.

On 20 December 2026 at 21:36 Manila time the live monitor connected using the restricted role, verified the webhook configuration and completed an empty sweep. The Supabase job ran successfully with zero settlements. No live payment delivery or receipt was exercised. Keep checkout closed pending end-to-end verification.

## How annual settlement works

1. The notification receiver validates the signature and stores a minimal event in D1. A hosted event must identify a TalaWorks invoice and exactly one paid PHP payment. A signed checkout outside the TalaWorks namespace gets 204 with no storage. Malformed TalaWorks references get 422. The hosted and direct success events can identify the same payment.
2. Every ten minutes the private monitor reads up to 20 open, bound annual checkouts for active owners from `tw_annual_monitoring.pending_v1`. The view contains only invoice ID, checkout ID, amount and start time. The merchant is fixed to `talaworks-annual-v1`. D1 holds a seven-minute lease and a cursor. Each run has six minutes. Interrupted batches resume from the previous cursor and unresolved claims return on the next sweep.
3. The internal reader retrieves the stored session from PayMongo. It checks live mode, invoice reference, PHP line item and total, payment ID, time, refunds, disputes and payment state. A matching signed live success event must also exist in D1. The reader signs a short-lived proof. A redirect, failed payment or notification alone cannot activate access.
4. The monitor can insert only the envelope and authentication code. The database job `talaworks-verified-annual-v1` runs every minute as the database owner. It checks the signature, a 15-minute validity window and the exact open claim before invoking the existing settlement transaction. The transaction locks the claim, verifies ownership and records the receipt and annual access together. A repeat proof cannot grant another term.

## Deployment and recovery

For a fresh installation, use the existing annual checkout schema and D1 notification and reconciliation tables. Apply the following changes in order. Never replay the provisioning steps over live credentials.

1. Apply [the restricted view and role](sql/annual-monitor.sql) and [the evidence queue](sql/annual-evidence.sql) as the Supabase database owner with pgcrypto in the extensions schema. Provision a unique login for `tw_annual_monitor` through uncached Hyperdrive. Bind it only as `TALAWORKS_BILLING_DB` on the private Worker.
2. Provision one random 32-byte key in the owner-only verifier and the same key encoded as hex in the API secret `TALAWORKS_ANNUAL_PROOF_KEY`. Keep PayMongo credentials on that API. Configure `TALAWORKS_ANNUAL_WEBHOOK_ID` for the existing live endpoint. Never log the keys, raw provider response or connection string.
3. Apply [the database schedule](sql/annual-settlement-schedule.sql) and [the D1 health table](sql/annual-monitor-health.d1.sql) in their respective databases. Bind `PAYMONGO_NOTIFICATIONS` to both Workers and the API's named entrypoint `AnnualCheckoutReader` as `TALAWORKS_CHECKOUT_READER` on the private Worker.
4. Enable only `TALAWORKS_MONITOR_REVIEWED`. Keep `TALAWORKS_ANNUAL_CHECKOUT_REVIEWED` and the alternative direct adapter `TALAWORKS_RECONCILIATION_REVIEWED` false. Set the private Worker cron to `8,18,28,38,48,58 * * * *` UTC. Connect the API to the default private entrypoint as `TALAWORKS_ANNUAL_BILLING`. Keep both checkout switches false. No direct SQL or admin session should ever cross a Worker binding.
5. Install [the disabled owner command](sql/annual-owner-command.sql) after the annual renewal procedures. Verify that the monitor, anonymous, authenticated and service roles have no execute permission on that function. The deployment does not configure payment methods or create a provider checkout.

## Owner command and receipt status

When approved, only the organization owner can request a checkout from a saved estimate. The API checks the origin, request contract, bearer session and owner status. The API signs each narrow database command with the dedicated owner-command prefix and a one-minute validity window. Supabase checks the active owner, locks the organization, checks the previous annual receipt, recomputes the price and rejects simultaneous open claims. A stale tab must reload the review. The signed checkout command cannot serve as evidence of payment.

One committed claim permits one provider request. A returned session ID is saved before retrieval and the checkout is bound before the customer receives the hosted URL. A lost response requires investigation. Never issue another POST to resolve an uncertain session. Resume and retry use only the same saved checkout after independently checking its status.

A successful provider read without a matching signed notification remains pending. A verified paid checkout submits proof for the existing Supabase job and returns `processing`. The page shows **Preparing your receipt** and switches to status reads every ten seconds for up to 90 seconds. The receipt and refreshed workspace status establish completion. The private monitor remains active even with both checkout switches off.

For a separately approved launch, verify isolated PayMongo Test Mode delivery first and confirm supported payment methods. Keep the direct settlement adapter off. The restricted database role requires execute permission only on `tw_annual_monitoring.owner_command_v1(text,text)` for checkout. It must never receive settlement or verifier access. Configure approved `PAYMONGO_METHODS` on the API, then enable the private and public checkout gates in that order. Pause new checkout by closing the API gate first, then close the private gate and revoke the command permission. Preserve monitoring for outstanding claims.

## Worker builds

Build both modules with Node compatibility enabled on the Workers. For a full source build the compatibility entry exports the reader and uses the owner service. The incremental release keeps the prior API as `annual-base.mjs` and re-exports its named entrypoints. Its fetch wrapper calls `annualOwnerEdge(request, env)` only when the public checkout switch is true. All other requests go to the original fetch handler. Preserve the existing API routing and bindings.

```sh
out=$(mktemp -d)
npx --yes esbuild@0.28.2 src/workers/annual-checkout-reader.mjs --platform=node --format=esm --target=es2022 --external:cloudflare:* --bundle --minify --outfile="$out/annual-reader.mjs"
npx --yes esbuild@0.28.2 src/workers/annual-owner-edge.ts --platform=node --format=esm --target=es2022 --external:cloudflare:* --bundle --minify --outfile="$out/owner-edge.mjs"
npx --yes esbuild@0.28.2 src/workers/private-annual-entry.mjs --platform=node --format=esm --target=es2022 --conditions=workerd --external:cloudflare:* --external:pg-native --bundle --minify --banner:js="import {createRequire} from 'node:module'; const require=createRequire('file:///billing.mjs');" --outfile="$out/billing.mjs"
```

Check `annual_monitor_health` for a recent timestamp, a connected database and a verified webhook. The read-only webhook check compares the live URL, enabled state, three events and signing secret inside the API. It cannot prove that PayMongo delivered a payment. Review `annual_reconciliation_runs` for lease and unresolved counts. Its confirmed count stays zero because the monitor only submits evidence. Use Supabase `tw_annual_monitoring.outcomes_v1` for cumulative settlement, rejection and error counts and `cron.job_run_details` for job failures. A repeated proof can increase the rejection count. A transaction error leaves evidence available for retry until expiry. The next sweep can obtain a fresh proof.

To pause processing, disable the database job and private trigger. Preserve the inbox and open claims. Verify the reader, database role and provider records before resuming. Never delete a pending claim or create a second charge to clear a timeout. The isolated fixture enables the command only in its temporary database.

## Isolated verification

Use Node 24 with the frontend and backend repositories side by side and dependencies installed. Install the test tools in a temporary directory. Run from the backend root.

```sh
tools=$(mktemp -d)
npm install --prefix "$tools" --no-save @electric-sql/pglite@0.6.3 @tailwindcss/cli@4.3.5 playwright
export TALAWORKS_TEST_PGLITE="$tools/node_modules/@electric-sql/pglite"
node --test tests/webhook-readiness.test.ts tests/annual-reconciliation.test.ts tests/annual-checkout.test.ts tests/annual-payment-flow.test.ts tests/order-review.test.ts tests/paymongo-webhook.test.ts tests/direct-api-policy.test.ts
node scripts/check-annual-payment-journey.mjs
node scripts/check-annual-monitor.mjs
node scripts/check-annual-owner.mjs
export TALAWORKS_SESSION_BACKEND="$PWD"
export TALAWORKS_SESSION_PLAYWRIGHT="$tools/node_modules/playwright"
export TALAWORKS_ANNUAL_CSS="$tools/annual.css"
"$tools/node_modules/.bin/playwright" install chromium
cd ../talaworks
"$tools/node_modules/.bin/tailwindcss" -i src/index.css -o "$TALAWORKS_ANNUAL_CSS" --minify
node tests/browser/annual-billing.mjs
```

The fixture runs the annual review, claim, settlement and receipt SQL against temporary PostgreSQL with minimal supporting tables. It uses in-memory SQLite for the inbox and substitutes local identity, service and PayMongo transports. The browser intercepts external requests. This verifies application behavior without money, live secrets or a merchant account. The test includes the private command adapter and a scheduled invocation with checkout disabled. The monitor fixture checks role limits, missing notifications, altered proofs, stale or mismatched claims and duplicate delivery. Verify actual PayMongo delivery separately before accepting customer payments.

## Payment notifications · 20 December 2026

The dedicated API now receives payment notifications. Checkout, reconciliation and entitlement activation remain separate. The original billing design below describes future work.

1. In PayMongo, open **Developers → Webhooks**. Edit the existing TalaWorks endpoint if there is one, or choose **Add endpoint**.
2. Enter `https://talaworks-api.ceintelly.com/api/v1/webhooks/paymongo` with no trailing slash or query string. Use `payment.paid`, `payment.failed` and `checkout_session.payment.paid` on the same endpoint.
3. Save the endpoint. Check that the Worker secret `PAYMONGO_WEBHOOK_SECRET` contains the signing secret for this exact endpoint and mode. Recreating an endpoint can require a new secret. The API secret key has a different purpose. Never enter either key in the URL or in the frontend.
4. Verify delivery in the [PayMongo dashboard](https://dashboard.paymongo.com). Expect HTTP 204 for a valid event and its exact retry. Opening the URL in a browser sends GET and returns 405. A missing, expired or invalid signature returns 401. A configuration or storage outage returns 503 so the provider can retry. For setup details see the [official webhook guide](https://docs.paymongo.com/docs/developer-tools-webhook-setup-management).

The Worker verifies the timestamp and signature over the unmodified request body. Only the three listed events with matching payment statuses are eligible. The private D1 binding `PAYMONGO_NOTIFICATIONS` keeps event and payment identifiers, mode, event type and timestamps. It never stores the raw body. Conflicting reuse of an event ID in the same mode returns 409. Paid and failed notifications never overwrite each other. Merchant-wide events do not establish that a payment belongs to TalaWorks. The receiver never writes an invoice or updates a subscription directly.

For deployment, keep the existing Worker bindings and apply [the notification schema](sql/paymongo-notifications.d1.sql) to a dedicated D1 database. Bind it as `PAYMONGO_NOTIFICATIONS` on the direct API Worker. Keep both existing API review switches enabled. Run `node --test tests/paymongo-webhook.test.ts` with Node 24. The tests sign synthetic requests using disposable credentials and use in-memory SQLite.

Production Worker version 33 was built from the previously deployed version 32 with only the webhook import, exact path dispatch and [receiver](../src/workers/paymongo-webhook.mjs) added. Six isolated tests passed. Public checks confirmed GET 405, unsigned and invalid signature POST 401, health and account options 200, and anonymous organization read 401. Successful delivery from PayMongo still needs verification.

## Original design and planning assumptions

The following sections preserve the original product proposal. Use the annual release and recovery instructions above for current operations.

### Goals and decisions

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

## Standard list pricing continuation (2026-12-13)
The earlier pending database list-rate wording is superseded for the standard preview by the existing domain and quota candidates: 1 included decimal GB with confirmed subscription and 100 USD cents per additional GB per month. Null additional GB remains no confirmed entitlement. No historical SQL changed. This does not approve tax, FX, invoice, proration, grace, actual payer contract or live merchant terms.

The new versioned source catalog `2026.12-standard-v1` serves only GET /api/v1/pricing/standard (no query parameters or account fields); this endpoint intentionally returns public list metadata even when the gateway is unavailable and does not alter readiness. Its status is preview-only, checkoutAvailable and entitlementGranted are false. Reuse the existing integer subscription estimate and organization database plan helpers. No provider access, database mutation, payment authorization, actual quote or entitlement. Contracted pricing remains separate and is not repriced.

Frontend strict catalog parser and Settings & Billing estimate use the same version, four recurring components and decimal units. A 10-staff, 5-extra-GB, 1-TB estimate is 5300 cents/month; 63600 cents annually. New tests check route method/query rejection, no upstream calls, amount parity and invalid quantities. Existing 75-step SQL installation baseline passed at [49072564056](https://github.com/georgekarlr/talaworks-backend/actions/runs/49072564056); new Node tests require fresh CI. The full-product roadmap is in the [frontend development branch](https://github.com/georgekarlr/talaworks/blob/d3-owner-attachment-reconciliation/docs/full-product-integration-roadmap.md).

Next: private durable versioned price rows and contract snapshots, payer allocation/role and quote/invoice schema, authorized APIs, verified payment inbox/outbox and transactional entitlement fulfillment. Keep payment and quota activation closed until commercial terms and end-to-end correctness are reviewed. Continue D3 operational and concurrency verification independently.
