# 13D20F — atomic removal finalization

## Goal and decisions
Shared PostgreSQL, existing RLS and real user sessions. Exact published applicant attachment in an unsubmitted draft only. No actual deletion, provider billing/usage/plan checks, backups, CI, isolated database or machine password. No activation.

## Before / after
Before: positive removal observation never released attempted-file allocation. After: the closed administrative record function matches durable dispatch, immutable attempt, pending reservation and canonical observation digest; records observation, marks attempt cleaned, releases exact file allocation, updates draft revision and appends audit in one transaction. Original history remains. Unknown result stays held, exact completed acknowledgment is idempotent. The old retention and attempt guards allow only the matched administrative transition. Removal job rows are now metered as tenant data; migration requires empty job ledger. No new external grants. The digest correlates evidence, not provider authentication; independent exclusive writer assurance and trusted adapter remain prerequisites.

## Architecture
```mermaid
flowchart LR
 A[Approved draft removal] --> S[One-use dispatch]
 S --> B[Exact B2 version adapter]
 B --> E{Positive verified result?}
 E -->|Yes| T[Atomic PostgreSQL finalization]
 T --> R[Release file allocation]
 T --> H[Preserve immutable history]
 E -->|No| K[Retain charge]
```

## Implementation
1. Applied hosted migration. Exact original SQL recovered from migration history because the initial repository write failed after the successful database response; do not rerun migration.
2. Compose private spend/remove/record ports with no public execution path. No provider replay after ambiguous response.
3. Remaining: authenticated user/owner request and approval route, trusted administrative execution and writer assurance, recovery of expired approvals and uncertain dispatches, live B2 configuration, broader output/retention policy and payment transport.
4. Remaining quota work: paid-term admission, completion accounting for removal and bounded critical permission/audit growth. Hard enforcement interlock stays in place; removal rows counted but no new dedicated reserve. No claim of complete quota enforcement.
5. Production entrypoint and finished-product testing still pending. SQL and TypeScript runtime behavior untested; a failed finalization after actual provider removal would retain charge until trusted reconciliation.

## UI
Retain existing cancellation-only attachment UI and neutral labels. No deployed functionality or manual change. No live provider operation, build, CI, test, or paid infrastructure change.
