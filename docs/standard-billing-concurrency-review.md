# Parallel billing review and inactive command contract
2026-12-13 — disposable only, no hosted migration or payment.
## Baseline and goals
[CI 49081851340](https://github.com/georgekarlr/talaworks-backend/actions/runs/49081851340) at b7d64c08ed08b057b4c09ad052a7f850db6848a8 passed 498 Node tests per runtime, 75 Python tests, 64/70/75/77/79 native installation and sequential regression checkpoints. Frontend 156 tests passed at the previous pricing preview head. Retain those gates and exact SQL unchanged. Establish actual overlapping quote and confirmation requests before any trusted adapter, public billing routes or checkout.
## Before and after
Previously: private serializable SQL commands tested sequentially. Now: independent fixed scratch PG17 sessions use actual organization/account locks. A third session observes an idle-in-transaction holder after the insert, then observes the contender waiting on a database lock before releasing the holder. Compare committed IDs, require exactly one quote/evidence or invoice, and require a fresh exact replay. Only SQLSTATE 40001 or 23505 conflict is allowed from a losing request, or an identical committed ID. Timeouts, permission errors and unrelated failures are not accepted. A later committed same-count staff replacement must reject the old draft in a fresh transaction. This last test does not prove a simultaneous membership revocation/confirmation race; that remains a separate gate.
```mermaid
flowchart TD
 A[Verified private scratch cluster] --> S[Fixed synthetic setup]
 S --> H[Holder serializable command]
 S --> C[Contender serializable command]
 H --> O[Observer confirms holder and actual lock wait]
 C --> O
 O --> R[Commit holder and classify contender]
 R --> F[Fresh retry and exact persisted identity]
 F --> N[Fresh stale-scope rejection]
 N --> D[Destroy scratch cluster]
```
## Decisions and implementation sequence
1. Reuse fixed 79-step preparation and managed permission brackets. Add one exact-pinned setup source, an 80-source preflight and separate native run. The setup commits synthetic accounts only in the verified scratch cluster, since two independent connections cannot see uncommitted fixtures. Destroy the whole cluster rather than deleting historical immutable rows. No user data, live DSN, network, provider or credentials. Parallel session launch and observation closures are created only after existing socket, version, role and marker checks. Bound sessions, lock/statement timeouts, wait observation, subprocess timeouts and cleanup.
2. Concurrent exact quote replay and invoice confirmation; assert persisted row counts, identical replay ID and nonpayable invoice state. Commit a synthetic same-count staff change, reject stale confirmation on a fresh transaction and assert no extra invoice or workflow activation. No automatic retry in application code.
3. Add four Python regressions for preserved 79 prefix, pin and byte budget, conflict classification and strict result/session labels. Native SQL race and new tests remain pending CI.
4. Establish an inert exact command contract for a future trusted adapter. The request carries scoped account/org/contract or quote UUID, request UUID, whole GB/TB and interval or explicit confirmation. No caller-supplied payer, session, count, price or payment status; return only nonpayable draft ID. No HTTP handler or transport is registered by this contract. Subsequent trusted credential/session binding, serializable transaction retry policy, sanitized quote projection, read/confirmation UI and explicit activation require separate review.
5. Future work: concurrent membership/role/session changes, sponsorship consent/lifecycle, production transaction adapter with authenticated claims, server quote details and exact frontend integration, payment ledger and fulfillment; D3 operational ledger testing remains independently pending. Existing UI design and user manual unchanged, because no newly accessible behavior. No production changes, merge, deploy or activation.
