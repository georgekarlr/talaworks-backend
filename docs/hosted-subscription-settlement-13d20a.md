# 13D20A — private subscription settlement and owner capacity

## Goals and decisions
One organization subscription: $29/month, first active staff member included, $1 per additional active staff member, 1 GB logical database included, $1 per additional decimal GB/month, $10 per managed decimal TB/month. BYOS file fees remain customer-provider charges. Shared PostgreSQL/RLS, actual users, no machine account, no provider billing/usage/limit checks, backup, CI or isolated databases.

## Before / after
Before: estimates and an unprovisioned quota counter; no invoice/payment ledger. After: private RLS-protected immutable approved invoices and matched receipts, exact one-time fulfillment of purchased database GB, owner-only real meter projection through existing organization-details response. No invented paid invoice, fake capacity, automatic debit, webhook or live merchant credentials. Invoice amount is integer USD list price plus explicitly approved locked PHP amount/reference; the latter must come from an authorized merchant-approved quote, never user input or a guessed FX/tax policy.

## General and specific logic
The private admin-only issue function counts active members server-side and stores exact quantities, term, merchant and approved PHP payable amount. Overlap denied; request-key replay returns the same invoice only if unchanged. The admin-only post function is a trusted confirmation boundary, NOT payment-provider signature verification; it compares approved invoice currency/amount/merchant, immutable provider checkout/payment/event IDs, time and term, locks org/quota rows, stores receipt, then sets exact additional GB in one transaction. Duplicate IDs cannot grant capacity twice. No external EXECUTE or schema access. Expired/future/overlapping terms fail closed; invoice cancellation, mid-term upgrade/proration, refunds, expiry/grace and automated renewal remain unimplemented. Paid file TB is recorded on invoice only: no destination quota provisioned. Hard database quota enforcement stays disabled until completion reserves exist; no deletion or storage gate change.

## UI and architecture
```mermaid
flowchart LR
 U[Organization owner] --> O[Existing organization detail API]
 O --> Q[Logical database meter]
 A[Authorized merchant approval] --> I[Private invoice]
 V[Independently verified payment] --> R[Immutable receipt]
 I --> R
 R --> E[Exact database entitlement]
 E --> Q
```
Adapt existing Capacity & Billing design. Read-only meter independent of checkout, show provisioned capacity separately from plan estimate; owner only, no original filenames. Frontend integration separate source commit. No public payment routes.

## Next
Integrate provider-authenticated checkout, reconciliation, invoice lifecycle and actual price policy with eligible merchant representative, then lifecycle reservation/enforcement, paid file allocation, safe file removal/recovery, provider destination and Worker activation. No assumption of credentials or policy. No CI, build, tests, backups, postchecks or infrastructure billing/usage checks.
