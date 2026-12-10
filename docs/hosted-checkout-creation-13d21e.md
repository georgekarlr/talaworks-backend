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
