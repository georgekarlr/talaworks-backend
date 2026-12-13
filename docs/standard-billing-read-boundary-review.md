# Authorized completed billing read boundary (inactive)
2026-12-13. [Backend CI 49122947881](https://github.com/georgekarlr/talaworks-backend/actions/runs/49122947881) passed 528 Node tests/runtime, 110 Python tests and all 95 native sources including terminal closure contention and denial of further writes. Frontend [210 tests](https://github.com/georgekarlr/talaworks/actions/runs/49122795114) passed.
## Decisions / before and after
Before: independently tested journal projections with no application read envelope. After: one fixed, unmounted POST read candidate with two strict operations: authorized discovery and explicit completed-history for exact account, contract and optional already-known successor cycle. No discovery of arbitrary successor cycles or incomplete journals. Identity comes only from verified session. Revalidate after read; no raw provider data, writable commands, payment or release authority.
```mermaid
flowchart TD
 U[Current authenticated session] --> H[Unregistered read candidate]
 H --> V[Rate and session verification]
 V --> T[One authorized serializable snapshot]
 T --> P[Exact bounded read projection]
 P --> R[Session revalidation and no-store response]
```
## Implementation
1. Narrow read port and fixed versioned envelope; reject caller actor, malformed references, wrong contract, missing completion, repeated identities, contradictory or payable records.
2. Candidate requires explicit synthetic review opt-in, fixed origin/path, JSON and bearer framing, bounded body/result/deadline, rate admission, no redirect or automatic retry. No production mount.
3. Disposable adapter binds canonical payer/session, resolves account and reads all requested completed evidence within a single existing serializable fixture transaction. Add native 95-source assertion of exact history and wrong payer/contract/deleted session denial. No SQL pins modified.
4. Six Node regression tests expected (534/runtime); 110 Python tests and 95 sources unchanged. Frontend uses injectable scoped read transport and existing journal parsers. Existing Settings & Billing UI/manual unchanged.
5. Actual managed serving port, release admission, browser workspace, incomplete journals, mutation transport, durable cross-session policy, payment and fulfillment remain blocked.
