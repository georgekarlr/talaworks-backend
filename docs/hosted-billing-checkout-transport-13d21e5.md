# 13D21E.5 — trusted checkout transport (inactive review candidate)

## Goals and decisions
Extend the existing request-owned billing transport rather than add another signing key, machine login, generic RPC dispatcher or new infrastructure. Reuse E.1–E.2 checkout provider adapter and E.4 canonical actor/session proof, with four exact RPC names and operation-specific payloads. Retain the private administrator checkout functions and existing immutable binding table. All changes are uninstalled source candidates; no provider credential, key provisioning, grant, public route, real checkout or live payment.

## Cause and before / after
Before: checkout create/resume required injected private administrative ports and could not use a real payer session. After: the request-owned transport verifies the canonical user and uses the real JWT with the billing-domain proof for the fixed claim, observe, resume and finish operations. The current active organization owner must also be the original invoice payer. One creation claim is permanently unique for an invoice; a private immutable association records its original payer/session. Creation and resume share a conservative 60-second admission per payer across invoices and sessions (application policy, not a provider limit). The provider ID observation is record-only; exact replay is idempotent and conflicting IDs are rejected. Resume requires an observed ID and a user-created claim; administrator-only claims remain admin-only. A fresh authorized session of the same eligible payer can resume. Final binding verifies current payer and term and exact immutable observation; provider URL is delivered only after strict retrieval and committed binding acknowledgment. No amount, merchant, checkout ID, proof or provider response is accepted from the browser.

## Architecture
```mermaid
flowchart LR
 U[Future billing UI] --> V[Canonical actor and session]
 V --> T[Request-owned billing transport]
 T --> C[Signed claim or resume]
 C --> D[Private invoice and admission]
 D --> P[One POST or existing GET]
 P --> O[Record known provider identity]
 O --> G[GET same session and verify]
 G --> R[Revalidate user]
 R --> B[Signed finish and immutable binding]
 B --> H[Verified hosted URL]
 P -->|Unknown| X[Hold for review]
 G -->|Uncertain| X
```

## General and specific logic
1. Extend the uninstalled E.4 proof operation allowlist with checkout-claim, checkout-observe, checkout-resume and checkout-finish. Keep the same independently verified real JWT, active principal, live Auth session row, HMAC domain, short expiry and nonce. Exact public wrappers use fixed payload shapes and remain revoked. No generic caller-selected operation or signing endpoint.
2. The new E.5 SQL candidate adds RLS-protected, private claim-actor and admission tables. Claim checks current owner, invoice payer, merchant, current term, absence of receipt/binding, cooldown and unique creation claim. Commit claim before POST. No user association is backfilled for older admin-created claims.
3. Observation can preserve an exact known ID under the original still-authenticated claim session even if owner or term changes. It grants no binding, URL disclosure, capacity or entitlement. The transport uses a separate bounded observation call even if the HTTP request was cancelled after receiving a usable provider identity. If the token/session is revoked, the provider response is lost, or the observation cannot be confirmed, hold the claim for administrator recovery; do not repeat POST. No background recovery guarantee.
4. Resume uses the database-stored ID only; require current eligible original payer, immutable claim association, consistent observation/binding and new cooldown. Reuse the same retrieval adapter. A new session of the same payer is permitted for resume, not for recording a prior session's creation response. Finalize only after the provider GET validates the exact active session, approved amount/reference and hosted URL, canonical actor revalidation and DB authorization. Existing administrator-only binding helper is unchanged; the wrapper uses the same private immutable binding table and checks the committed tuple.
5. Transport methods expose only status, reconcile, createCheckout and resumeCheckout to trusted server callers. Checkout methods require explicit server-owned reviewed payment method configuration. The source does not register an HTTP handler. Future status polling must stay local; checkout and reconciliation are explicit requests, not automatic retries. Status remains unchanged (an observed but unbound claim is review-required; resume requires explicit user intent).
6. At consolidated acceptance cover two competing claim requests, payer cooldown across invoices/sessions, missing association, wrong claim/session/merchant, cancellation after provider response, revocation between creation and observation, ownership change, wrong stored checkout, conflicting binding, paid/expired/processing provider state, lost acknowledgment and safe same-session resume. Review transaction locks, privilege/owner defaults, exact allowlist, provider schema and shared admission controls. No build, SQL runtime test, CI, actual payment, merchant access, deployment or migration was performed.

## UI
Adapt existing Capacity & Billing design only when activated. Keep Pay/Resume as explicit actions, display authoritative local status and no raw provider data or filename. Existing UI and user manual unchanged. No hosted URL is stored in billing tables.

## Remaining work
13D21F: review canonical Worker route registration, direct-origin CORS, request and global rate/admission policy, exact activation gate, webhook event compatibility, settlement and status response contract. No production activation before isolated acceptance and authorized merchant approval. Existing read-back refund/dispute contract, lost-ID recovery, price/FX/tax approval, provider test-mode isolation and return-to-invoice routing remain blockers. Supabase session-row presence alone is not proof of all Auth lifetime policies; canonical verification remains required. Current Supabase docs reviewed: https://supabase.com/docs/guides/auth/sessions and https://supabase.com/docs/guides/database/functions ; changelog markdown unavailable through web retrieval.
