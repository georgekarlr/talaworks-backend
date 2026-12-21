# 13D21C — closed payment and real-user recovery integration

## Goal and decisions
Reuse immutable invoice/checkout/receipt and storage attempt/recovery ledgers; shared PostgreSQL/RLS, no machine login, no isolated DB, infrastructure billing/usage checks, backup, CI or provider action. No payment or recovery RPC grants, secrets, jobs or routes activated.

## Before / after
Before: provider event verifier required an externally injected expected invoice and admin settlement port. After: live signed provider event authentication produces only a redacted fixed projection, which a separate 32-byte server ingress key signs for a single closed database RPC. SQL validates the envelope/merchant/expiry and delegates to the same private atomic checkout/receipt/entitlement transaction; admin wrapper retains postgres session restriction. No caller-supplied price overrides. Original event body not intentionally stored; deployment must prevent request-body logging. Exact receipt replay idempotent, different event IDs for same payment require reconciliation under existing ledger. No checkout creation, price approval, refund, future-term or renewal policy added. Live merchant configuration and provider payload compatibility remain outstanding.

Recovery: new closed signed open/observe calls use actual operator JWT, pre-existing distinct owner-approved job, current group Owner/Manager, matching session and physical binding, and exact unknown/spent dispatch. No JWT rewriting. Open freezes attempt; positive read-only scoped inspection reuses original single/multipart evidence logic and records held observation only. No publish, absence inference, capacity release, provider retry or deletion. Original machine candidate remains historical. Operator job creation, trusted private routing, expired/unknown reconciliation and destructive removal transport remain pending.

## Architecture
```mermaid
flowchart LR
 P[Provider signed event] --> W[Raw verification / redacted projection]
 W --> R[Dedicated signed settlement RPC]
 R --> L[Existing invoice / receipt / entitlement]
 U[Live operator / approved recovery job] --> O[Signed open / freeze]
 O --> B[Read-only B2 inspection]
 B --> E[Signed positive observation / hold]
```

## Implementation steps and UI
1. Install closed payment ingress key table, fixed payment RPC and core settlement split; no key installed. Add provider authentication and bounded standalone webhook handler. Keep handler unmounted pending authorized live config and integrated deployment. No merchant setup or transaction performed.
2. Add two closed actual-user recovery RPCs and shared provider inspection adapter. No job seeded and no external grants. Use separate list-only B2 credentials. Existing user proof key must be provisioned and operator execution isolated from transfer credentials.
3. Remaining: eligible authorized merchant configuration, locked approved pricing, checkout creation and binding, verified ingress key provisioning and exact RPC grants, real B2 config, operator workflow and removal dispatch/finalization transport, explicit retention policy, integrated production release. No user-facing behavior changed; retain current UI and manual. No builds/tests/postchecks. Runtime, SQL guards, signatures, provider schema and adapter integration remain untested.

## 13D21D — payment projection contract alignment

Goal: reject provider identifiers outside the existing closed settlement contract before signing or sending the evidence. Before: the shared event identifier check accepted a prefix without a suffix and up to 160 total characters; the v4 SQL ingress accepts exactly cs_, pay_ or evt_ followed by 1–150 ASCII letters, digits, underscores or hyphens. After: the common parser validates the exact prefix and suffix independently, for all three identifiers. Invalid evidence is rejected by the existing authenticator and never reaches settlement transport. No provider schema or SQL change.

Architecture: signed provider event → existing raw authentication → strict identifier projection → existing HMAC envelope → closed v4 settlement RPC. The existing design, inactive release posture, merchant checks and atomic receipt/entitlement logic remain unchanged. No route mounted, credentials supplied, database grants changed, provider action, deployment or user guide change. Source review only; end-to-end payment and provider payload compatibility remain unverified. At consolidated acceptance cover empty and 151-character suffixes, allowed 1- and 150-character suffixes, invalid characters, wrong prefixes, signature failure and valid signed evidence; confirm rejected input does not invoke settlement. All other 13D21C activation prerequisites remain outstanding.
