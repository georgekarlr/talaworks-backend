# PayMongo billing and payments implementation

Selected provider: PayMongo. 2026-11-30. Planned integration, not deployed. TalaWorks bills only its own software, storage, capacity and negotiated services; no collection of application fees for organizations, wallet, payouts, marketplace or payment routing across other products. An authorized, eligible merchant/business representative must approve account activation and live configuration. Do not reuse another product's credentials, webhook signing secret, customer IDs, payment intents, invoices or entitlements. If a shared merchant integration is later approved, explicitly isolate product namespace, legal seller, environment, order mapping and accounting; no implicit C-Market dependency. Reuse architecture, not records or secrets.

## Goals and decisions

Keep Personal free; Organization USD $29/month, 1 included staff member, $1 per additional distinct billable staff per payer, optional TalaWorks Storage $10/decimal TB/month only when purchased. Managed organization database included; included database GB/add-on rate, tax, FX, proration, annual terms still require approval (do not silently adopt legacy prototype allowance). Customer-owned file storage does not incur managed file fees. Custom licensed deployment and services quoted separately; customer-supplied DB/storage not billed as TalaWorks capacity. Billing payer never gains case access. One billing account may fund explicit allocations to multiple groups without duplicate base/member count. No demo payments, fake invoices, local/offline fallback, automatic upgrades or silent charges.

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
