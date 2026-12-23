# 13D17 — organization logical database quota

## Goals and decisions

Shared PostgreSQL with existing Auth, tenant RLS and authorization. One 1 GB (1,000,000,000 bytes) standard organization subscription allowance across every group. Additional whole GB are USD 1/month. File bytes remain in the separate B2 quota. No provider billing, usage, limits, backups, isolated PostgreSQL or CI. No custom account. No payment or activation in this phase.

## Before / after

Before: frontend and backend estimates only; no authoritative logical byte counter. After: organization quota row, transactional row-delta accounting, initial baseline within a single migration and owner-only private projection. Actual confirmed entitlement is initially null, not a fabricated subscription. Enforcing a hard limit remains disabled until confirmed payment and bounded completion reservations are connected. Existing writes and authorization continue.

## General and specific logic

Charge UTF-8 bytes of PostgreSQL's complete canonical JSONB row text (logical-json-v1), with UTC/ISO date rendering and no physical disk overhead multiplier. Includes organization, groups, invitations/memberships, grants, published forms, applicant data, history, all durable attachment metadata/attempts/dispatch/retention-related records and provider binding metadata. Counts neither actual B2 object bytes nor shared Auth/challenge/global platform configuration. Global audit records with no org are excluded. Attribution for child tables resolves existing parent foreign keys. Organization scope changes are denied rather than silently shifting data. Inserts/updates/deletes adjust the counter atomically; failed writes roll back. Accounting runs with a narrowly bounded trigger function owned by the database owner, without altering RLS on source records or granting external table access. Organization creation initializes its quota row. Normal FK-governed organization removal can cascade to its counter; no deletion route is added. Truncation is rejected to avoid drift.

The single organization quota row serializes concurrent byte deltas only within that tenant. No global quota counter, no provider usage measurement. Baseline obtains short lock timeout and bounded statement deadline; if busy it fails rather than missing writes. The row delta path uses the same serialization rules as the baseline. Future schema changes must extend attribution and plan a transactional rebaseline if measurement version changes. The full row JSON representation is a logical policy, not actual physical disk. Per-row overhead of serialization, counter lock contention, exact timestamp formatting and child attribution behavior still require finished-product testing. Multi-row and multi-org writes can deadlock under contention; retry policy must not replay uncertain external writes.

## Architecture

```mermaid
flowchart LR
 U[Users] --> W[Worker]
 W --> D[Existing authorized PostgreSQL domain writes / RLS]
 D --> T[Organization row delta trigger]
 T --> Q[One quota row per organization]
 P[Future confirmed subscription entitlement] --> Q
 Q --> M[Future owner capacity API]
 W --> B[Private B2 file quota]
```

## UI

Reuse existing Capacity & Billing cards, no new layout or filenames. Actual server-provisioned allowance and current logical usage must stay separate from a prospective price estimate. No public RPC or frontend behavior change here; existing user manual remains unchanged.

## Implementation sequence

1. Install metering and private capacity projection (this migration).
2. Connect fixed authenticated owner read API and existing meter; expose no tenant row data. Define stable server error mapping.
3. Add payment-confirmed entitlement mutation and bounded lifecycle reservations for submissions, decisions, provider evidence, cleanup and status history. At the hard limit, preserve reads and permitted disposal; admission of new work must reserve sufficient completion bytes. Only then enable enforcement. Do not treat a default counter row as an active subscription.
4. Complete distributed concurrency, provider configuration and runtime deployment; finish product then test and fix bugs as directed.

No billing or infrastructure usage inspection, backups, CI, tests, builds, post-migration verification or paid resource changes.
