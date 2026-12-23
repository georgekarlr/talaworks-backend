# 13D21E.3 — independent payment reconciliation (inactive candidate)

## Goals and decisions
Reuse the current private invoice, checkout binding, receipt and exact entitlement transaction. Adapt StudyVerse's owner-scoped provider retrieval pattern, not its Payment Intent identity, credentials or data. No provider writes, public route, secret provisioning, live payment, schema installation or deployment. All changes are source candidates on the existing review branch.

## Cause and before/after
Before: settlement required a real provider event ID and exact repeat of that event; independently read-back paid evidence could not settle without inventing an event identifier. After: the receipt explicitly distinguishes first-settlement source (provider-readback versus event-reference); only the read-back path may omit an event ID. An immutable separate event-reference table records the first real event associated with a receipt, including existing historical references, without rewriting a previously issued receipt. The same payment/checkout/merchant/amount/currency/time must match across both paths; a different event ID, payment, or invoice conflict fails closed. The quota transaction remains single and exact, never additive. Existing historical event-reference rows are not represented as verified webhooks solely because an ID exists.

## Architecture
```mermaid
flowchart LR
 U[Future verified payer] --> T[Private bound invoice lookup]
 T --> P[Authenticated PayMongo GET]
 P --> V[Strict paid evidence projection]
 V --> A[Private read-back settlement]
 W[Existing authenticated webhook] --> E[Closed event RPC]
 E --> C[Shared atomic receipt core]
 A --> C
 C --> R[Immutable receipt and event reference]
 C --> Q[Exact organization entitlement]
```

## General and specific logic
The trusted admin target lookup verifies current active organization owner, original invoice payer and merchant; only the bound session is eligible. The source never takes checkout ID, price or raw evidence from a browser. Using the fixed GET endpoint and bounded existing HTTP transport, require exact live checkout session ID, invoice reference, PHP line item amount, one quantity and a bounded payment array. One paid payment with matching amount/currency, valid payment ID and paid timestamp at or after invoice creation is required. Failed attempts are ignored; paid plus another uncertain attempt, duplicate IDs, malformed records or a paid record on an expired session are denied. Missing paid evidence returns payment-unconfirmed, not failure/expiry or permission for a new charge. Explicit no dispute and empty refund array are required for automatic recovery; the public Payment Resource reference does not guarantee these fields, so missing data must remain held until an authoritative provider response/inspection contract is confirmed. A valid paid response is not proof of payout, refund absence after the observation, or merchant activation. Only a matching committed receipt acknowledgement returns fulfilled.

The review SQL preserves existing historical receipt event IDs, drops their NOT NULL restriction only with a source check, and makes the core use a separate event-reference uniqueness constraint. Exact event repeats and exact read-back repeats do not grant again; a later first matching event may be attached to a read-back receipt. Different event identities still require reconciliation. The closed public event wrapper remains unchanged and requires a valid real event ID. The private read-back wrapper rechecks payer and bound checkout before the common core; no grants and no browser access. Existing current-term fulfillment restrictions and quota policy remain. A historical or expired-term new settlement, unbound checkout, lost session ID, refund/dispute and conflicting event require explicit review. No deletion, automatic correction or replacement session.

## Implementation and acceptance sequence
1. Review the additive private SQL candidate after E.1–E.2; it has not been installed. Existing historical event IDs are copied to the new immutable association table. Runtime migration, role behavior and historical compatibility are untested.
2. Compose the server-only read-back adapter with trusted target and settlement ports. Both must use verified current actor/session and committed private database calls. Actual transport, owner-session reauthorization after read-back, and durable request throttling remain pending; do not mount a route or expose provider credentials.
3. Confirm PayMongo GET schema including explicit refund/dispute evidence with authorized isolated test integration; if absent, design a separately verified read-only inspection rather than infer no refund/dispute. No real provider request or payment is performed in this stage.
4. At consolidated acceptance cover no paid record, one paid record, failed-plus-paid, duplicate/ambiguous paid records, mismatched session/reference/amount/currency/environment/time, missing refund/dispute fields, owner revocation, unbound session, late event after read-back, read-back after event, exact repeat, conflicting event ID, concurrent settlement and lost acknowledgement. Confirm one receipt and no repeated quota effect.
5. Continue E.4 trusted authorization, rate limit and reconciliation/status transport, then F webhook integration. Confirm isolated provider test configuration, authorized merchant and price policy before any release.

## UI
Retain existing Capacity & Billing environment and neutral status presentation. No filename, raw provider payload or provider credential in UI. No user-facing behavior activated, so user manual unchanged.

## References
- StudyVerse source: https://github.com/georgekarlr/studyverse-hyperdrive-worker/blob/stage-1/src/paymongo-reconciliation.ts
- PayMongo Hosted Checkout: https://docs.paymongo.com/docs/payment-channels-hosted-checkout
- Checkout resource: https://docs.paymongo.com/reference/checkout-session-resource
- Payment resource: https://docs.paymongo.com/reference/payment-source
- Payment reconciliation: https://docs.paymongo.com/docs/payment-acceptance-payment-reconciliation
- Events: https://docs.paymongo.com/docs/developer-tools-webhooks-events

No build, CI, live schema changes, actual provider operation or deployment; source review only. The adapter and SQL are inactive and untested.
