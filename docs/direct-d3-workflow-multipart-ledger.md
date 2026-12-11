# Closed D3 multipart ledger foundation

## Goal / decisions
Reuse the existing 10 MiB reservation/staging ceiling and D2 geometry planner (8 MiB preferred, two parts for this bounded interval). Keep the current signed single-reservation ceiling at 5,000,000 bytes until multipart serving is integrated. Attempt ID doubles as application multipart session ID; no duplicate D2 reservation or physical charge. Distinct immutable multipart dispatch/acknowledgment relations rather than weakening the single-write unique constraints.

## Before / after and cause
Previous D3 attempt permits one dispatch and one observation; multipart needs start, two sequential parts, and finish. Add kind and geometry to canonical attempt, separate ordered immutable dispatch and acknowledgment ledger, private claim/spend/observe/status bodies, symmetric provider identifier ownership and completion reserve accounting. Existing single path retains its cap and separate ledger.

## Architecture
```mermaid
flowchart LR
 R[Exact reservation] --> A[Shared attempt / session identity]
 A --> S[Start spend / ack]
 S --> P1[Part 1 spend / ack]
 P1 --> P2[Part 2 spend / ack]
 P2 --> F[Finish spend / ack]
 F -. future verified publication bridge .-> C[Committed receipt]
 A --> B[Shared admission and completion reserve]
```

## Specific logic
- Inactive 67-table prerequisite, empty attempts/holds; new multipart gate constrained false. Geometry 5,000,001..10,485,760 bytes, partBytes=min(bytes-1,8,388,608), two parts. Fixed sequence 1..4, exact FK, immutable rows, no repeat dispatch, no gaps; missing acknowledgment prevents further spends. Start/finish have no part metadata, part rows bind exact geometry and SHA-1/SHA-256. Positive ack uses same operation/intent and provider ID; shared registry accepts only same attempt reuse. Explicit deny-insert triggers remain on both ledgers.
- Private claim and scope preserve current user/session, reservation, visibility and binding, use same common budget and cancellation checks. Existing single scope remains unchanged. Progress reports confirmed sequential parts/bytes and pending part; no raw provider metadata. Status does not distinguish confirmed finish from unresolved finish yet (both finalize_pending). Future work projection needs exact internal dispatchability and observed final generation.
- Extend logical meter to 56 relations, 69 total tables, five reserve tables. Provisional multipart hold 98,304 bytes (64 KiB + 8 KiB per four operations), single remains 69,632. New rows consume hold while original actual-byte meter remains sole used_bytes writer. No release of held attempts or physical capacity on expiry, finish or uncertainty. Registry row charges remain ordinary metered bytes pending reserve sizing review.
- SQL does not itself establish provider acknowledgment provenance; a future trusted adapter and exact signed operations must do that. No finish-to-publication bridge yet. New TS contract reuses geometry/progress/part validators, no provider or route. Existing D3 reservation signed cap remains unchanged.

## Implementation sequence
1. Add separate multipart ledger and geometry, private operation bodies and shared generation/hold accounting.
2. Add exact work projection (provider session, ordered acknowledged part intents, dispatchability, final generation), explicit unknown handling and verified publication bridge without bypassing single ledger protections.
3. Integrate signed operation inventory, scoped provider adapter, bounded multipart routes, readback and receipt. Reconcile reservation cap only when composed. Extend recovery and removal, admission, frontend, then consolidated testing.

## UI / limitations
Existing UI and guide unchanged; no filenames. No tests, CI, builds, migration execution, credentials, grants, provider calls or deployment. All new functions revoked and hard-off guard intact; multipart mutations cannot succeed. SQL catalog/constraint naming, dependency chain, lock order, source type compatibility and provisional reserve sizing unverified. No live multipart transfer or final publication claimed.
