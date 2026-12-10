# 13D20H — paid file-enabled organization quota policy

## Goals and decisions
Keep shared PostgreSQL, actual user sessions, tenant RLS and the existing application meter. Standard subscription includes 1 decimal GB database capacity; additional database GB USD 1/month; managed file allocation USD 10/decimal TB/month; BYOS retains independently configured customer allocation with no managed fee. No infrastructure billing/usage/plan checks, backups, CI, separate DB or machine password. No active organization enrollment, payment or provider operation.

## Before / after
Before: enforcement could be enrolled only for data-only organizations. After: one fixed policy mode on the organization quota row, with separate admin-only initial file enrollment. Paid term matches invoice, checkout, payment and exact database allowance; managed TB is converted to decimal bytes. All registered managed destinations, even disabled ones, share the paid organization allocation. New destination allocation increases, enablement, file reservation and new canonical attempt must satisfy the paid term and, for managed mode, aggregate allocation. BYOS requires paid term but uses its own destination quota. Existing destination quota, attempt budget and domain authorization remain. A downgrade/expiry denies new applicable work without deleting files or shrinking allocations automatically.

## General and specific logic
Existing row meter serializes policy checks on the quota row, preserving case/attempt reserves. Data-only mode unchanged. File mode admits new discretionary database growth under current paid subscription and database headroom. Existing bounded authorized canonical attempt, dispatch, receipt, recovery/removal metadata and exact auxiliary completion transitions may exceed the logical quota, like essential case/security transitions. New reservation, claim, draft and unrelated content changes cannot use completion exception. Existing spend/observe/publish does not receive a paid-term gate in its shared destination helper. Existing provider/domain authorization, expiry, revision and evidence checks still apply; these may independently deny completion. Per-row 16 KiB exception is a design estimate, not a proven aggregate bound. No unlimited quota claim. Legacy multipart and historic file records require separate transition before enrollment. Initial enrollment requires destination bindings/budgets, no prior reservations/attempts/output drafts, current paid allowance and existing unfinished case reserves. Do not automatically enroll an organization. No automatic conversion of already-enrolled modes.

## Architecture
```mermaid
flowchart LR
 U[Authorized applicant/staff] --> W[Existing user-session domain operations]
 W --> Q[One organization quota row]
 P[Confirmed invoice / checkout / receipt] --> Q
 Q --> D[Logical database allowance]
 Q --> M[Shared managed decimal TB allocation]
 Q --> B[Independent BYOS destination allocation]
 L[Existing admitted lifecycle] --> Q
```

## Implementation steps and UI
1. Install paid managed allowance helper, exact new-work checks, file-mode completion classification and explicit file enrollment boundary. Retain data-only path.
2. Current Capacity & Billing contract unchanged; existing enforcement flag will reflect enrolled policy. Before live rollout, surface actual paid term, managed allocation and admission exceptions using existing card layout, update guide only with actual user behavior. No filename exposure.
3. Remaining: payment-backed destination provisioning/activation, safe mode conversion and downgrade/reallocation, verified recovery/cleanup operator route, 32-destination manifest scope redesign, actual credentials and trusted payment transport. Existing registration remains inactive-only. No storage gates or RPC grants changed.
4. Deploy integrated product and perform final tests/fixes. SQL/TypeScript runtime, lock interactions, exact auxiliary completion limits and accounting classification are untested. No tests, builds, postchecks, backup, CI or paid resource changes.
