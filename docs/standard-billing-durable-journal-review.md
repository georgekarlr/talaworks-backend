# Disposable durable request reservation review
2026-12-13. Baseline [backend CI 49108412544](https://github.com/georgekarlr/talaworks-backend/actions/runs/49108412544) at f56e5dc3245c92db74e0fba77c81c63e5673a936 passed 513 Node tests/runtime, 96 Python tests and 88 native sources. [Frontend CI 49108468168](https://github.com/georgekarlr/talaworks/actions/runs/49108468168) passed 181 tests.
## Goals / decisions / before and after
Before: original request recovery depended on an injected local storage protocol. After: one immutable reservation slot per account in the disposable PG17 database, bound to the verified principal/session. A stored command is canonical and bounded, and load derives authoritative historical outcome from existing immutable draft rows. A missing draft is nonterminal. The database generates the record from typed arguments; caller cannot supply identity or mark success. Same-session reload/disconnection can recover command and outcome without browser storage. A matching existing reservation is not a new dispatch authorization. This is an intentionally limited experiment: no rotation/reset, no cross-session transfer, no actual production storage; existing quote/confirmation execution is NOT bound to the journal.
```mermaid
flowchart TD
 A[Scoped synthetic reservation] --> B[Session and payer locks]
 B --> C[Immutable per-account journal slot]
 D[New connection after lost acknowledgment] --> B
 B --> E[Load stored canonical command]
 C --> E
 E --> F[Read-only historical reconciliation]
 F --> G[Not observed or committed nonpayable reference]
```
## Specific implementation
1. Preserve 88-source prefix, add exact 89th scratch-only fixture. RLS, no direct app table access, owner-only immutable row/truncate guards, restricted wrappers and ACL checks. Explicitly reject changed commands, mismatched session and already committed request reservation.
2. Connected driver reserves a synthetic quotation with a deliberately lost post-COMMIT acknowledgment; closes connections, reloads exact command from a fresh connection, blocks a different request, obtains existing-reservation for exact retry. Execute original quote in the test separately, reload historical outcome without resubmission; verify counts, mutation rejection and deleted-session denial. This is real storage across connections within one disposable cluster, not host restart/persistent production storage.
3. Add strict adapter projections for reservation status and journal entry. Expected 513 Node tests/runtime, 98 Python tests and 89 sources. Fresh automatic CI required. Existing 88-source mode remains independent.
4. Frontend inactive restore model accepts the server-shaped record and checks scope and exact historical outcome; no dispatch or live browser persistence. Existing design and user manual unchanged.
## Limits
Single immutable slot; no release, rotation, multi-account contention, competing reservation race, runtime credential binding, transactional enforcement on submission, invoice journal native scenario or new-session recovery tested. No live API, deployment, migrations, payments or capability activation. D3 operational review remains pending.
