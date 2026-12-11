# 13D20C — case completion reserves and current subscription term

## Goals and decisions
Shared PostgreSQL, existing RLS, one organization logical quota, 1 decimal GB included and $1 per extra GB per month. Existing user authorization, no infrastructure billing/usage checks, provider limits, CI, backup or isolated databases. No new payment, credential, destructive file action or deployment.

## Before / after
Before: canonical storage attempts had their own reserve but data-only submission receipts, workflow and audit were unreserved. After: reserve 32 KiB per unfinished draft or submitted case, including existing open cases; accounting remains transactional with source rows. The 32 KiB is a conservative application design estimate, not measured or proven sufficient. Existing used bytes unchanged by backfill; existing attempt reserve totals preserved. No quota becomes active through this migration.

## General and specific logic
The existing row meter creates a reserve on draft insertion. Only the draft-to-submitted/discarded transition, case workflow/events and the exact corresponding audit events draw down positive measured growth. Normal metadata edits, new attachments, forms, group/member records and other audit events do not consume case reserves. The terminal case-close or discard audit releases unused reserve in the same transaction. Unknown upload attempts retain their own independent reserve. Backfill holds unfinished cases, excludes already closed/discarded cases, and does not modify their content or status. Scope is resolved from existing tenant-owned rows, never from a client-supplied budget or case ID without domain authorization. No external table/function grants. Existing RLS remains unchanged.

Private current-term helper joins the immutable invoice and confirmed receipt to the current entitlement and derives an active flag using the paid period. Expiration does not delete data or clear purchased quantity; new admission policy, grace/renewal and over-quota handling require integration. Managed TB recorded in paid invoice is not yet provisioned to physical destinations.

## Architecture
```mermaid
flowchart LR
 U[Authorized applicant/staff] --> D[Existing submission/case transactions]
 D --> M[Row delta meter]
 C[Case completion reserve] --> M
 A[Independent file-attempt reserve] --> M
 M --> Q[Organization used and reserved bytes]
 I[Confirmed invoice/receipt] --> T[Current paid term]
 T --> F[Future admission enforcement]
 Q --> F
```

## Implementation steps
1. Install and backfill case reserve table with transaction-level accounting.
2. Reuse meter to consume reserves for bounded case lifecycle and release on terminal audit.
3. Install private paid-term projection.
4. Remaining: cover exact provider-publication auxiliary rows, reservation/removal/recovery and critical authorization/audit operations; handle stale/inactive term and downgrade without deleting existing records. Existing hard-limit CHECK interlock remains. Case reserve consumption and release order, lock order, actual upper bounds and source trigger behavior require integrated testing. No claim of full enforcement.
5. Connect provider/checkout transports, actual B2 configuration, safe removal, activate integrated runtime and perform finished-product tests.

UI uses existing owner database meter; reserved bytes include cases in server accounting, no new layout or API contract. Manual unchanged because current UI already describes reserved capacity and inactive enforcement. No builds, CI, postchecks or paid resource changes.
