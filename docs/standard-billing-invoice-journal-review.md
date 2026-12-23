# Disposable invoice reservation handoff review
2026-12-13. Baseline [backend CI 49110970572](https://github.com/georgekarlr/talaworks-backend/actions/runs/49110970572) at ca564f9d4988805b6719b872d0fd94820632c207 passed 513 Node tests/runtime, 100 Python tests and all 90 native sources including exact reserved quote enforcement. Frontend [189-test CI](https://github.com/georgekarlr/talaworks/actions/runs/49110389455) passed.
## Goals, decisions, before and after
Before: one immutable quotation reservation, no bound invoice execution. After: preserve the quote slot and add one immutable invoice slot per account referencing that reserved committed quote. Derived contract binding, canonical payer/session checks, current scope and expiration at reservation, exact stored request at execution, existing confirmation engine rechecks current eligibility. No unbound wrappers restored, no new Auth privileges. The old quote-only mode remains independently verified. All invoices remain nonpayable synthetic drafts. This is a scratch experiment, not a payment integration.
```mermaid
flowchart TD
 Q[Immutable quote reservation] --> D[Committed quote draft]
 D --> R[Explicit invoice review reservation]
 R --> C[Exact binding and current authorization]
 C --> S[Existing scope and expiry comparison]
 S --> I[Nonpayable invoice draft]
 I --> H[Read-only historical reconciliation]
```
## Implementation steps
1. Append pinned 91st scratch-only source, new private RLS table with immutable triggers, strict wrappers, parent quote and actual contract binding, ACL checks. No direct grants on private table, no application routes.
2. Adapter uses strict existing command/receipt parser and contract-bound journal projection. Connected test covers missing reservation, wrong quote/request/session, no unbound writes, lost reservation acknowledgment, changed staff scope after reservation, cancellation rollback, lost execution acknowledgment, one exact historical invoice reference, preserved original quote and deleted-session denial. Native counts one quote, one invoice, one invoice reservation. Restore synthetic staff only for independent next assertion; no real records.
3. Preserve all prior checkpoint modes, literal insertion and syntax preflight. Expected 513 Node tests/runtime, 102 Python tests, 91 sources. Fresh automatic CI pending.
4. Frontend inactive contract-bound invoice restore checks original historical quote, current selection and exact result. No user-facing changes, existing design and manual unchanged.
## Limits
One quote and one invoice slot per account, same session only, no journal rotation/reset, multi-account reservation contention, durable cross-session policy, production least-privilege role, serving transport, payment, entitlement, migration or deployment. Existing D3 operational acceptance pending.

## CI repair (2026-12-13)
[CI 49111377989](https://github.com/georgekarlr/talaworks-backend/actions/runs/49111377989) at 73d0115cdc41dd7e605de2b73b30d5faa148dca2: both Node jobs passed 513 tests, Python passed 102, and all 91 SQL sources installed. Connected invoice review stopped at its invalid-confirmation assertion: parseBillingReviewCommand throws RangeError synchronously before connecting; the test incorrectly passed the call result to assert.rejects. Changed to assert.throws with RangeError, verified no additional connection opens and no invoice reservation exists. Added three Node tests for synchronous validation, parameterized distinct reservation/execution wrappers and invoice journal projection. Expected 516 Node tests per runtime; 102 Python tests and 91 source pins unchanged. [Frontend CI 49111428897](https://github.com/georgekarlr/talaworks/actions/runs/49111428897) passed 192 tests. Full connected invoice verification still pending; defer journal rotation until baseline passes. No SQL, authorization, frontend or manual changes.
