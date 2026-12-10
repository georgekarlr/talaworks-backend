# 13D21E.4 — verified payer status and reconciliation transport (review candidate)

## Goals and decisions
Extend the current native Tala verified-user session architecture, without a machine login, broad service-role credential or new infrastructure. Use the existing request-owned RPC and bounded JSON transport patterns, but a separate 32-byte billing proof key and HMAC domain. Keep all three fixed RPCs revoked and the key table empty. SQL review candidate only, dependent on reviewed E.1–E.3 installation. No public route, live configuration, payment operation or production change.

## Cause and before / after
Before: the independent PayMongo read-back adapter depended on unconnected private administrative ports. After: an inactive transport binds the canonical verified actor and session to a short-lived signed envelope, using the real user JWT and publishable key. Database proof validation independently checks authenticated role, issuer, audience, nonanonymous JWT, active principal, exclusion of machine identity, live Auth session row, signature, expiration and nonce. Fixed operations check current active organization owner and original payer against the invoice. A private admission row permits one reconciliation start per payer per 60 seconds across sessions and invoices; the unique attempt is tied to invoice and session and consumed only in the settlement transaction. Uncertain outcomes retain the cooldown and do not authorize another checkout. The 60-second value is a conservative application policy selected for review, not a provider limit.

## Architecture
```mermaid
flowchart LR
 U[Future existing billing UI] --> V[Canonical user verifier]
 V --> T[Request-owned billing transport]
 T --> S[Signed status RPC]
 T --> A[Signed reconcile open RPC]
 A --> G[Committed per-payer admission]
 G --> P[Existing PayMongo GET adapter]
 P --> R[Reverify actor and session]
 R --> B[Signed settle RPC]
 B --> C[Existing atomic receipt core]
 C --> S
```

## General and specific logic
Status returns only invoice ID, approved integer PHP minor amount, currency and a bounded local state: invoice-issued, checkout-review-required, payment-unconfirmed or fulfilled. Fulfilled describes the historical committed receipt, not current entitlement availability or payout. No payment method, merchant reference, provider URL, payment identifier or private payload is exposed by status. The server must authorize the payer for every status call. Reconciliation reads status first and skips provider access if already fulfilled or no bound checkout exists. After durable admission, the existing server-side adapter reads the exact bound checkout, validates paid evidence and returns unconfirmed or calls the private settlement transport. Reverify the canonical actor/session after provider I/O; the database checks ownership and live session again and consumes the matching unexpired admission atomically with receipt settlement. No frontend-supplied provider evidence. The current strict refund/dispute fields gate remains unchanged. Unconfirmed, throttled or transport error is not payment failure or permission to create a new charge. Lost settlement acknowledgement can be checked via local status. The RPC proof nonce cleanup is bounded to expired proof rows only.

## Implementation sequence and review
1. Review E.1–E.3 and the new SQL candidate in an isolated authorized test environment. All new private tables have RLS and revoked external access; fixed public SECURITY DEFINER wrappers remain closed. No grants or signing key provisioning.
2. Connect the request-owned transport to the existing canonical verifiedTransferActor only after runtime admission and allowlist review. Verify owner/actor/session binding, real JWT and separate proof key. The session-row presence check supplements, not replaces, canonical verification; it does not prove every Auth timeout policy.
3. Test concurrent attempts across invoices and sessions, 60-second cooldown, expired or wrong admission, replay, wrong scope, revoked payer/session, bad proof, same receipt via webhook and read-back, missing refund/dispute data and lost acknowledgement. Verify default privileges and ownership, lock ordering, RLS and proof key isolation before considering activation.
4. Route status and reconcile only after explicit release review. Checkout create/observe/resume/finish still require a separate trusted transport; not wired here. Return a clear rate-limit result and no-store response at the future HTTP boundary; this source collapses failures into a generic error. Global admission/rate limits, provider/merchant test contract, pricing approval and production configuration remain outstanding.
5. Preserve the existing Capacity & Billing design. Future status polling must not automatically trigger provider reconciliation; use explicit owner request and local status. No UI or user manual changes now.

Supabase references: https://supabase.com/docs/guides/auth/sessions and https://supabase.com/docs/guides/database/functions . Current docs reviewed; changelog markdown was unavailable. No runtime SQL tests, builds, CI, credentials, actual provider calls, deployment or database mutation performed. Source candidate only.
