# Phase 49D.4 — actual data-only quota trigger regression

## Baseline
Backend 1ee729e5cf2d9aef6068cdd2e43e41e8b9909d6c CI 49537685342: both Node matrices 626/626, actual 12-input core SQL and selected hosted session/paid predicate tests passed, billing SQL passed. Worker 49537685194 passed. No backup feature.

## Goals, before/after, cause and decisions
Previously the later hosted function body comparison and five-function subset executed the paid predicates but not actual row accounting. Extract five additional reviewed definitions including latest account_database_quota_v1, exact scope and byte calculation, and its file-mode helper dependencies. Install them on twelve actual core candidate tables in the existing rollback-only PostgreSQL fixture. Use column-compatible synthetic quota and paid records, explicitly set fixture-only enforcement (not real enrollment). The exact trigger serializes on quota row; measure row deltas and case holds; independently recalculate logical UTF-8 JSONB charge from actual rows. Simulate a full allowance by temporarily adding a counter offset, then remove it. Test actual authenticated RPC operations with two organizations and three accounts: unconfirmed default, independent tenant accounting, idempotent draft and hold, save not consuming completion reserve, quota denial of draft/edit with rollback, expired term denial for new draft, existing receipt submission/approval/closure, unused reserve release, pause and membership revocation after expiry. No price change, provider or activation.

## Architecture
```mermaid
flowchart LR
 A[Actual C2/C3/D1 RPC] --> T[Exact later row trigger]
 T --> Q[Organization logical counter]
 T --> H[Case completion reserve]
 P[Synthetic matched paid term] --> T
 Q --> V[Independent recomputation]
 H --> V
```

## Implementation
1. Extend source extractor with separate --quota mode (catalog comparison inventory now 12; previous observed 10 matches unchanged).
2. Include quota fixture after earlier selected function tests within the same transaction; create minimal private quota tables and attach trigger to actual core tables only.
3. Assert exact errors, counters and reserves; preserve prior tests and rollback. Run existing independent backend CI.
4. Next test observed concurrent admission against shared quota lock and reconcile full hosted schema dependencies/enrollment guard. Existing UI design and manual unchanged.

## Limits
CI pending. Scope/byte functions newly selected from repository have not been compared to hosted bodies in this turn. No full hosted schema replay, actual enrollment trigger, storage allocation, file lifecycle, actual payment verification or concurrent quota test. Offset is artificial capacity pressure, not a 1 GB data write. Actual SQL functions execute on candidate schema with fixture dependencies. No live DB operations, deployment, feature activation, credentials or provider calls.
