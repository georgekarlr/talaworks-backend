# Closed D3 reservation discovery and unspent retirement

## Goals / decisions
Give the current organization owner a bounded metadata-only page of eligible closed reservations, and allow explicit retirement of an expired claimed attempt with no durable spend. Preserve the original records, settle only the unused logical completion reserve, and release physical reservation charges only after immutable retirement plus zero hold. No expiry-only release, no provider operation, no historical purge.

## Before / after and cause
Previously closed never-claimed retirement required a known ID, while claimed-but-unspent attempts remained held. Add page and separate exact unspent retirement marker, shared budget lock, ordinary dispatch/observation/publication freeze and atomic settlement. Historical submitted attachments remain included and charged; no retention duration, automatic purge or deletion right inferred.

## Architecture
```mermaid
flowchart LR
 Q[Owner closed reservation page] --> N[Never claimed]
 Q --> U[Claimed with no spend]
 N --> R[Existing closed retirement]
 U --> F[Immutable freeze and zero hold]
 F --> C[Reconciled charge and attempt admission]
 R --> C
 D[Any durable dispatch or evidence] --> H[Existing recovery path; held]
 S[Submitted / historical attachment] --> P[Preserve content and records]
```

## Specific logic and implementation
1. Require inactive 80-table prerequisite and existing retirement hard-off gate. Add immutable private RLS unspent retirement relation, composite FK to exact canonical attempt/reservation/destination/org and deny-insert review guard. Existing shared lock serializes ordinary ledger inserts and retirement. Meter metadata; 81 proposed tables / 68 metered / five reserves.
2. Current active owner only, exact org/reservation, locked visit/step/unit/destination/reservation/attempt. Reservation expiry plus 120 seconds, noneditable scope. Require canonical receipt and object identity, exact actor/scope, existing hold, no single/multipart dispatch or observation, generation identity, publication, recovery, cancellation, prior ordinary retirement or competing D2 attempt/session. Durable spend-before-mutation invariant is necessary; no proof of external provider absence. Retain immutable attempt identity. Settle unused hold and decrement reserved_bytes only; ordinary meter retains actual used_bytes. Existing terminal marker and zero-hold predicate for unspent path in charge/field count and global/destination admission. No historical revisions modified. Replayed request returns existing receipt only when current scope and hold remain valid.
3. Owner page 1..10 rows, UUID cursor, exact current active owner, no provider identity/content/filenames. Select only closed expired never-claimed or exact unspent candidates; no retired records. Advisory only; actual commands recheck full conditions under locks. No provider lane or secrets.
4. Add signed closedReservationPage and retireUnspent (39 operations), inspection POST /reservations/page and /reservations/retire-unspent (26 total endpoint candidates), exact request and result, same admission and 4 KiB response cap. Existing never-claimed retire endpoint reused. No new grant or mount.
5. Retention policy: preserve finalized submitted/accepted and historical attachment contents and publication history, including hidden or cancelled unit content unless separately authorized policy explicitly defines otherwise. Detached drafts alone use existing verified cleanup path. No deletion of submitted content, no arbitrary retention duration or automatic sweep. Future retention policy must explicitly define eligible lifecycle, audit and legal requirements before purge.
6. Next: reconcile existing source dependency and provider isolation, trusted quiescence and read-only inspection credentials, workflow admission and owner configuration, frontend with existing design, then consolidated testing/fixes.

## UI and limitations
No current UI or user manual change, no filename. No tests, CI, builds, migration, grants, credential changes, live provider calls, deletion or deployment. Source only; all gates remain off. SQL/TS compatibility, lock order, accounting and canonical provider mutation invariant require consolidated review. Page bounds output not database scan cost. Editable expired claimed-unspent cases remain held; only closed units covered. No historical purge implemented or operational release claimed.
