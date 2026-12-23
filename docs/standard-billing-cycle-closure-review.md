# Disposable completed review cycle closure
2026-12-13. [Backend CI 49111792318](https://github.com/georgekarlr/talaworks-backend/actions/runs/49111792318) passed 516 Node tests/runtime, 102 Python tests and 91 SQL sources including connected invoice enforcement. [Frontend CI 49111428897](https://github.com/georgekarlr/talaworks/actions/runs/49111428897) passed 192 tests.
## Goals / decisions / before and after
Before: one immutable quotation and invoice slot but no completion marker. After: exact committed pair and explicit closure append one immutable private marker per account. Read-only history remains accessible to the original verified payer/session. Closure is a prerequisite for future rotation, not rotation itself. No unresolved cycle abandonment, reopen or new cycle creation. No production changes.
```mermaid
flowchart TD
 Q[Committed reserved quote] --> C[Explicit completion review]
 I[Committed reserved invoice] --> C
 C --> V[Exact pair and session verification]
 V --> H[Immutable closure marker]
 H --> R[Read-only historical references]
 H --> X[Deny subsequent draft and reservation writes]
```
## Specific implementation
1. Preserve 91 pins; append fixed 92nd scratch-only source. RLS owner-only marker, immutable update/delete/truncate guards, exact closure function and strict read projection. Check current payer/session and both historical draft identities before append. Exact closure retry returns already-closed, different pair blocked. No new direct table grants.
2. Reuse existing lock order and revision row; advance revision in same transaction as closure. Four previously restricted reservation/creation functions check open cycle after canonical payer lock, with revision share lock. This is designed to reject stale serializable snapshots; overlapping closure/writer lock race still requires its own regression.
3. Extend independent connected driver mode: no close before invoice commit, mismatched pair denied, lost closure commit acknowledgment followed by load, exact repeat, revision advances exactly once, closed-cycle writes rejected, prior quote/invoice history unchanged, denied wrong/deleted session. Count one quote and one invoice. Earlier 91 mode independent. Expected 516 Node tests/runtime, 104 Python tests and 92 SQL sources; automatic CI pending.
4. Frontend inactive projection checks exact committed parent/child evidence and closure marker; reuse current design, no new user-visible operations or manual changes.
## Limits
One completed cycle per account in disposable fixture. No rotation, new cycle creation, multi-tenant concurrency, cross-session recovery, production execution role or serving transport. No payment, entitlement, production migration or deployment. D3 operational ledger still pending.

## Connected overlap follow-up
[Backend CI 49112352791](https://github.com/georgekarlr/talaworks-backend/actions/runs/49112352791) verified all 92 sources, 516 Node tests per runtime and 104 Python regressions; [frontend CI 49112407772](https://github.com/georgekarlr/talaworks/actions/runs/49112407772) passed 195 tests. Extend the existing 92-source driver without changing SQL or source pins. Execution-first: hold an exact committed invoice replay before commit, observe the closure waiting on a real lock, release the replay, cancel closure after its SQL and require no closure marker or revision change. Closure-first: hold closure after SQL, observe invoice replay waiting, commit closure with lost acknowledgment, require stale execution serialization conflict and recover the original marker. Existing fresh-denial, exact repeat and history checks remain. No deletion/reset of journal data between cases. Three new Node unit tests check explicit confirmation, precommit validation/conflict and exact nonpayable closure projection. Expected 519 Node tests/runtime, 104 Python tests and 92 source pins; new race evidence pending CI. Rotation remains closed until these checks pass. No production changes.
