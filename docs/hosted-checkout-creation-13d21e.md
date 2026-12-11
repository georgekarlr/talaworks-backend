# 13D21E — closed checkout creation candidate

## Goals and decisions
Reuse the immutable approved PHP invoice, active organization payer and existing checkout binding. One durable creation claim per invoice. No automatic retry, new price policy, real merchant access, external RPC grant, production activation, provider transaction or UI change. This is an uninstalled SQL review candidate and inactive TypeScript source; do not run the SQL or enable checkout in this phase.

## Cause and before / after
Before: the administrator-only binding matched a provider checkout ID to an invoice, but no durable reservation preceded the provider request. A timeout after provider creation or competing requests could leave creation uncertain. After: a private administrator claim locks the organization and invoice, checks the current active owner, invoice payer, merchant, current term, receipt and prior binding, and commits an immutable unique claim before returning the locked invoice amount. A second claim is denied, even after an uncertain response. The private server adapter sends only the server-approved integer PHP amount and stable invoice reference, then validates the returned live session, line item, reference and hosted HTTPS origin. The finish transaction checks current payer and term again and invokes the existing immutable binding. The checkout URL is returned only after a matching committed response; it is not stored or logged here. A failed or lost response holds the claim for reconciliation, not automatic retry. The previous administrator binding remains privileged for existing operations; do not call it as an alternate checkout creation path.

## Architecture
```mermaid
flowchart LR
 U[Future verified payer boundary] --> A[Private claim transaction]
 A --> I[Immutable approved invoice and one-use claim]
 I --> W[Private provider adapter]
 W --> P[PayMongo hosted checkout]
 P --> V[Strict response projection]
 V --> B[Private finish and existing checkout binding]
 B -->|Committed| R[Checkout URL]
 W -->|Unknown| H[Hold for reconciliation]
 B -->|Unconfirmed| H
```

## General and specific logic
Use v2 Hosted Checkout as described in the current provider documentation: https://docs.paymongo.com/docs/payment-channels-hosted-checkout and https://docs.paymongo.com/reference/checkout-session-resource . The method list is a deployment-owned subset of reviewed QR Ph, GCash, card and Maya identifiers, not a claim of merchant availability. Both return URLs temporarily target the fixed existing app origin; future invoice-status routing is pending and a return never indicates settlement. Provider fees are not passed on; a single invoice summary line matches the approved gross payable total. No additional pricing, invoice lines, tax/FX computation or provider data is inferred. Current documentation also shows sparse creation responses and different webhook envelopes: required response fields and event-ID-bearing shape must be verified at consolidated acceptance before activation. If missing, hold rather than relax validation or create another session.

## Implementation and acceptance sequence
1. Review the closed SQL claim/finish candidate and existing immutable ledger; migration is not installed. No external role receives execution or table access.
2. Reuse the bounded JSON HTTP transport for the private v2 adapter; explicit fixed host, no redirect following, integer amount and no automatic retries. Require a fresh trusted claim; do not expose the internal adapter.
3. Connect an actual verified payer/session and trusted private administrator transport only after authorization review. Both port responses must represent committed transactions. Reauthorize before future public URL delivery; never accept payer, amount, return URL or merchant config from the browser.
4. Implement provider reconciliation, authorized lookup/retrieval, expiry, and recovery of lost provider and binding responses before enabling the service. A permanently held claim currently requires explicit reconciliation; neither expiry nor automatic release is implemented. Account eligibility and approved price/FX/tax terms are still required from an authorized merchant representative.
5. At consolidated acceptance cover simultaneous claims, revoked payer, existing binding/receipt, stale term, mismatched response amount/reference/environment, arbitrary checkout host, transport timeout, lost commit acknowledgement, provider response shape, and exact settlement without duplicate entitlements. SQL, source runtime and live provider compatibility remain untested at this checkpoint. No CI, deployment, database mutation, live payment or secret provision.

## UI
Adapt the existing Capacity & Billing environment when the complete flow is available; no filename, payment credential or provider object should appear. The current UI and user manual are unchanged because no new user-facing behavior is enabled.

## Cross-project source review and PayMongo documentation — 2026-12-11

Read-only source review, no changes to reference repositories:
- StudyVerse: https://github.com/georgekarlr/studyverse-hyperdrive-worker/blob/stage-1/INTEGRATION.md and https://github.com/georgekarlr/studyverse-hyperdrive-worker/blob/stage-1/src/paymongo-reconciliation.ts . Reuse authoritative local payment state, owner-scoped throttled recovery, independent provider retrieval, exact paid resource/environment/amount matching, and transactional fulfillment. Its QR Ph Payment Intent identity and product entitlement logic are not interchangeable with Hosted Checkout.
- CPOS webhook: https://github.com/georgekarlr/ceintelly-paymongo-webhook/blob/stage-1/src/webhookGuards.ts and https://github.com/georgekarlr/ceintelly-paymongo-webhook/blob/stage-1/src/index.ts . Reuse raw-byte signature verification, live/test separation, event classification and explicit committed-fulfillment acknowledgement. Do not copy its broad service-role credential, full payload forwarding or verbose payment diagnostic logging into TalaWorks.
- CPOS gateway: https://github.com/georgekarlr/cpos-hyperdrive-gateway/blob/main/src/rpcJsonbContractA6.ts . Its exact RPC argument contract demonstrates the importance of fixed typed boundaries; do not reuse its payment RPC or Hyperdrive transport for TalaWorks HTTP-first settlement.

Provider documentation: https://docs.paymongo.com/docs/payment-channels-hosted-checkout , https://docs.paymongo.com/docs/payment-channels-hosted-checkout-quick-start , https://docs.paymongo.com/docs/payment-channels-key-concepts , https://docs.paymongo.com/docs/developer-tools-webhooks-events and https://docs.paymongo.com/docs/payment-channels-go-live-checklist .
- Keep Hosted Checkout v2 as the candidate: provider recommends v2 for new hosted integrations; the Payment Intent may not exist until payment and may change with retries. Bind by checkout session ID and stable invoice reference, not latest intent ID.
- **Blocking contract gap:** documented v2 create response can contain only session ID, URL, environment and timestamps. Current strict projection requires reference and line items and would reject that response after creation, leaving a held claim. Implement durable recording of the returned session ID before full validation, then authoritative server-side retrieval of the same session with strict reference/amount/currency/merchant/environment validation before binding or URL release. Verify exact retrieval endpoint and actual response shape; no blind repeat POST and no unverified provider response.
- Provider says a QR code expiring is not session expiry; an active session can accept a new attempt. Retrieve/reuse the same session after owner authorization, and require provider-confirmed terminal expiry before any reviewed replacement policy. No automatic replacement under current immutable one-claim design.
- Use checkout_session.payment.paid, not the Payment Intent events used by reference projects. Official examples show differing event envelopes, including one without a stable event ID. Keep stable ID requirement pending authorized test evidence; do not manufacture an event ID or copy another product's event parser.
- Test-mode end-to-end coverage with separately isolated configuration is required before live activation. Current source is live-only and inactive; test configuration/ledger isolation and complete return-to-invoice status routes remain missing. No merchant keys, actual provider requests, schema installation or live activation performed.

Follow-up priority: finish sparse-response identity persistence and retrieval/reconciliation before mounting any webhook or checkout route. Then implement verified owner/session transport, status and resume flow, and exact paid receipt handling. Retain no-store/redacted responses and do not reuse merchant credentials, webhook secrets, database rows or checkout objects between products.

## 13D21E.1–E.2 — immutable observation, retrieval and resume

### Goal, cause and before/after
The v2 create response is sparse (official quick start). Previously full projection ran immediately and discarded the session ID on missing details. Now the private provider adapter validates only the returned live session identity after the single create POST, commits the ID in a separate immutable observation row, then retrieves and validates that same session. Resume reads the recorded ID from the authorized invoice/claim and never creates a new session. The final binding additionally requires the recorded observation and checks current payer/term/receipt. An exact repeated observation is idempotent; a different ID or merchant is rejected. No URL or raw provider payload is stored. No payment settlement or entitlement is triggered by create or resume.

### Architecture
```mermaid
flowchart LR
 A[Committed one-use claim] --> P[POST v2 checkout]
 P --> O[Immutable observed session ID]
 O --> G[GET v1 same session]
 R[Authorized resume] --> O
 G --> V[Verify identity amount reference active state]
 V --> B[Recheck payer and commit binding]
 B --> U[Return verified hosted URL]
 G -->|Uncertain or paid| H[Hold for reconciliation]
 P -->|No known ID| H
```

### Specific logic and sequence
1. Extend the **uninstalled** E SQL candidate with an RLS-protected observation ledger and private administrator-only record/resume functions; revoke external execution. Preserve a known provider identity even when payer or term changes; disclosure remains separately denied. Conflicting IDs cannot be overwritten. Do not apply this review SQL yet.
2. Official endpoint reference: https://docs.paymongo.com/reference/get_checkout_sessions explicitly documents GET /v1/checkout_sessions/{id}; creation remains POST /v2/checkout_sessions. Resource and quick start: https://docs.paymongo.com/reference/checkout-session-resource and https://docs.paymongo.com/docs/payment-channels-hosted-checkout-quick-start .
3. A retrieval must match exact session ID, live mode, stable invoice reference, active status, approved single PHP line item/quantity and hosted HTTPS origin; payments must be an explicit bounded array of failed attempts or empty. Paid, pending, processing, unknown or malformed attempts are withheld from URL release, pending status/reconciliation integration. Merchant identity depends on exclusive server-owned credential configuration, not an independently verified merchant field in the response. Pass-on-fees true or another nonboolean value is denied; absent field is accepted under the server's requested false setting, subject to provider acceptance verification.
4. Both create and resume reuse the same retrieval and binding logic. The private adapter still has no database transport or public route. A cancellation after the identity is available does not intentionally skip the observation write. If creation succeeds but the HTTP response is lost/invalid or the observation commit cannot be confirmed, the one-use claim remains held; no automatic creation, lookup by guessed ID, or release. Resume recovers a lost binding acknowledgement only if the observation was actually committed.
5. At consolidated acceptance verify sparse create plus full retrieve, conflicting observation, concurrent claims, timeout before/after observation, retry of exact binding, payer revocation, merchant mismatch, paid/processing/expired state, unsafe hosted URLs and amount mismatch. Verify the real v2-created resource's GET response shape and status values with authorized isolated test fixtures. Source/SQL runtime and provider compatibility remain untested. No merchant access, live payment, database mutation, build, CI or deployment.

### UI and remaining work
Keep existing Capacity & Billing design and user manual unchanged. No new user-accessible route. Next E.3: authenticated provider paid read-back and idempotent receipt reconciliation, including separate provenance for read-back without inventing webhook event IDs. Trusted actor/session transport, lost-ID recovery, verified expiry policy, isolated test-mode configuration and authorized merchant approval remain release blockers.
