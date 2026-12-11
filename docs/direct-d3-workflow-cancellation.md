# Closed D3 cancellation and reservation management

## Goal and decisions
Allow applicants to discover and explicitly cancel their own never-claimed reservations in editable units, including expired reservations and hidden fields. Preserve all attempted or uncertain capacity holds. Use a new immutable cancellation marker rather than updating immutable reservation identity or deleting objects. No automatic expiry sweep, claimed-file cleanup, or provider call. Hard-off gate remains.

## Cause / before and after
All D3 reservations previously consumed destination bytes and field slots indefinitely. Cancellation records now exclude exact cancelled reservations from both calculations; shared object registry and logical database charges persist. Claim guard and reservation replay reject cancelled IDs. A bounded owner-only reservation page distinguishes reserved, expired, unconfirmed, committed and cancelled. No new success on stale revision: refreshed current revisions are needed for already-cancelled read-back.

## Architecture
```mermaid
flowchart LR
 A[Applicant editable field] --> P[Reservation page]
 A --> C[Confirmed cancellation]
 C --> L[Shared budget and destination locks]
 L --> N{Never claimed?}
 N -->|Yes| M[Immutable cancellation marker]
 N -->|No| H[Retain capacity for recovery]
 M --> Q[Exclude physical reservation charge and field slot]
 M --> R[Retain object identity and logical accounting]
```

## Specific logic and implementation
1. Add private RLS cancellation table, hard-false gate and insert guard. Require original applicant, signed context/session, exact registry and receipt, no D3 or D2 attempt by object or reservation, no multipart session by object, no publication. Claim/cancel use same budget lock; command locks canonical scope and destination before reservation, rechecks no attempt. No new provider or cleanup operation. Preserve original receipt and identity.
2. Cancel only editable current applicant unit at exact visit/step/unit revisions, explicit confirmation. Increment visit/unit once, step unchanged. Hidden field metadata can be listed/cancelled by its applicant but never exposes attachment contents. Cancelled records cannot be re-reserved using same request key; new reservation uses fresh key/object. No expiry-based release.
3. Extend original destination charge and field count predicates, metering scope/trigger allowlist by one relation. Proposed 67 tables, 54 metered, five reserves. Actual logical storage remains charged, no reserved-byte or attempt-budget release for attempted rows. Cancellation marker cost and revision updates are ordinary metered metadata, not completion-reserve draws.
4. Extend separate signed D3 inventory to 13 operations; add applicant-only GET /reservation-pages (three revision headers, page limit and optional after) and POST /attachment-reservations/{id}/cancel (three revisions, JSON confirm true, max 128 bytes) under the existing field path. Exact page/receipt projection; route-specific allowlists deny provider lane. Existing D2 unchanged. No mounting.
5. Reconcile cancelled reservation status with future recovery, multipart, admission and frontend. Complete product implementation before consolidated tests and fixes.

## UI and limitations
Reuse existing UI design; no filename. No user-facing behavior enabled, manual unchanged. No intermediate tests, CI, build, database access, migration, grants, credentials, live provider requests or deployment. SQL/TS compatibility and concurrency remain unverified; all new functions remain revoked and gate constrained false. The cancellation guard is defense in depth, not independently a complete scope authorization; only the private command may insert after exact canonical scope checks. Cancelled destination charge subtraction relies on immutable guarded marker. Terminal/noneditable abandoned reservations are intentionally not automatically released. Claimed/committed removal, unknown outcomes, operator recovery and multipart remain pending.
