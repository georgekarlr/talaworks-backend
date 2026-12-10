# 13D20B — checkout evidence and storage completion capacity

## Goals and decisions
Shared PostgreSQL, real user sessions and existing RLS. Organization subscription includes 1 decimal GB; additional GB cost $1/month. No provider billing/usage/limit inspection, backup, CI, isolated DB or machine password. No merchant activation or actual payment.

## Before / after
Before: administrative settlement matched amount and merchant but did not require an immutable checkout-to-invoice binding. The database quota had an unused reserved-bytes counter. After: an administrator-only checkout binding ties one exact provider session and stable reference to each approved invoice; new settlement requires that binding. A server-side raw-body HMAC verifier authenticates the configured environment and matches the event ID, paid payment, session, reference, PHP amount and time to an approved checkout. The port only reports fulfillment after a matching durable receipt. No public endpoint, secret or transport to the admin-only SQL is configured. Provider documentation contains multiple envelope examples; the verifier intentionally accepts only the event-ID-bearing form and rejects other forms pending integration with real provider evidence. No guessing amount, FX, tax, fee surcharge or merchant identity.

For canonical storage attempt/dispatch rows, reserve 64 KiB plus 4 KiB per dispatch (one for single, parts+2 for multipart) when the attempt is inserted. This is an application completion budget estimate, not physical usage or a tested upper bound. The existing transactional meter transfers positive measured ledger growth from reserved to used; on publication unused reserve is released. Unknown/expired attempts keep their hold. Existing empty inactive attempt ledger is a migration prerequisite. A hard enforcement interlock remains because other case rows, committed attachment metadata and audit/history changes are not yet covered; remove it only after full bounded completion integration. No new public grants or credentials, no provider writes.

## Architecture
```mermaid
flowchart LR
 E[Authenticated provider event] --> V[Signature and exact invoice match]
 V --> P[Future trusted settlement transport]
 P --> L[Immutable payment receipt]
 L --> Q[Organization entitlement]
 A[Canonical attempt] --> R[Completion reserve]
 D[Ledger row delta] --> Q
 R --> D
```

## Implementation and remaining steps
1. Install immutable private checkout binding and update settlement guard.
2. Implement composable signature verification and settlement port. Require a real authorized merchant representative and approved price terms before any live checkout configuration. No payment initiated.
3. Install canonical attempt reserve accounting and interlock. Cover all other lifecycle writes, including case decisions, receipt metadata, recovery, retention and removal; calibrate reserve bounds at finished-product testing.
4. Implement checkout creation/retrieval, durable inbox, trusted settlement transport, renewal/expiration and mid-term invoice policy. Continue B2 configuration, safe removal, payment and production deployment.
5. Test and fix at integrated finished-product checkpoint.

UI retains existing capacity card (already displays reserved bytes and enforcement state). No new user-accessible behavior, so no manual change. No CI, builds, tests, postchecks, provider limits or infrastructure billing checks. No actual checkout, payment, storage activation or deployment.
