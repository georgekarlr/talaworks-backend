# 13D9C — atomic reservation binding and capacity admission

2026-12-10. Predecessor 13D9B e12eeed036fd11be29436d2e59b6135a884a9b42.

## Goals and decisions

Keep existing canonical reservation quota accounting and one-attempt domain claims. Add a separate global and per-destination uncertainty admission budget without counting the same reservation twice. No additional infrastructure, Google Drive, CI, tests, builds, live verification, database execution or deployment. Existing production deny boundary stays in place.

## Before and after

Before: isolated v2 attempt and dispatch draft lacked a link to actual canonical reservations and current actor/manifest. After: [inert SQL extension](sql/hosted-canonical-capacity-13d9c.sql) binds canonical claim and v2 attempt in one transaction; rechecks exact domain context and capacity before every spend; adds unseeded configurable budgets and private wrapper drafts. Existing canonical reserve functions already charge applicant and output reservations under destination lock; this phase does not replace or duplicate them.

## General and specific logic

- Global singleton lock first, then existing canonical organization/group/submission/draft/reservation/destination locks and v2 attempt lock. Hold only during database transactions, never during provider I/O. Global lock protects capacity check plus new attempt insert across all destinations. All future budget writes and v2 admission writers must share the same discipline; existing legacy writer cutover remains mandatory.
- Existing destination_charged_bytes sums unreleased applicant and output reservation bytes; enforce against destination quota. Count the proposed attempt in a separate held-attempt count and byte budget (global and per destination). No extra physical quota charge. No default limits or policy rows: missing configuration denies. Administrative ceiling 1024 attempts/10 GiB is a draft bound, not a chosen production budget or measured capacity.
- Every v2 row, including reserved, executing, uncertain and stored, consumes admission budget. Expiry, acknowledged provider response, or missing object cannot release it. A later canonical publication transition may release only the extra uncertainty-admission hold while keeping committed physical quota charged; unknown cleanup requires separate proof. Current draft will eventually stop admission even for successful work until publication integration is added.
- Claim uses canonical applicant or output context and existing one-use claim, checks exact reservation, actor/session, destination/fingerprint/mode, expiry, revision, bytes/hash/MIME and object identity. Reject known legacy multipart or cross-reservation object collisions, including released rows. Derive multipart geometry from canonical bytes. Atomic failure rolls back canonical claim and new ledger row. Existing reserve API remains unchanged; no new reserve endpoint.
- Spend wrapper authenticates original machine, binds verified actor/session and manifest, rechecks exact live domain and unreleased canonical claim plus budget, then consumes v2 operation permission. Only positive acknowledged commit permits first dispatch. Repeat/unknown must never dispatch. Restore context on success; error aborts transaction. No provider provenance or publication asserted.
- New private function bodies have no public wrappers, execution grants or configured owner assignments. RLS, explicit revocations, unconditional interlock and rollback. Actual role grants, existing database compatibility, cross-legacy uniqueness under concurrent writers, exact machine authorization and complete removal of alternate dispatch/cleanup paths are mandatory before execution. Source is untested. No claim of deployed atomicity or safe migration of existing attempts.
- No UI design change, filenames remain private and manual unchanged.

## Architecture

```mermaid
flowchart TD
 R[Existing canonical reservation and charged bytes] --> L[Global budget lock]
 L --> A[Canonical actor, claim and destination locks]
 A --> Q[Global and destination admission budget]
 Q --> V[Atomic v2 attempt binding]
 V --> S[Revalidated single-use spend]
 S --> P[Future immutable provider dispatch]
 P --> U[Uncertain work retains both holds]
 P --> C[Future canonical publication]
```

## Cause and solution

Independent quota accounting could double-charge or permit unchecked ambiguous operations across destinations. Retain the original reservation as the physical charge, and serialize separate bounded attempt admission using one policy lock. Revalidate authorization and accounting in the same transaction as permission consumption.

## Implementation sequence

1. Add unseeded budget policy and atomic checks (this increment).
2. Bind existing domain claim and v2 attempt; add private machine-bound spend draft (this increment).
3. Implement exact immutable provider attempt isolation, canonical object identity across legacy families and cutover barriers; connect private machine HTTP transport and provenance.
4. Single transfer publication then multipart, private positive-evidence reconciliation and safe hold transitions. Add reviewed role/ACL assignments and limits with actual prerequisites.
5. Production registration only after enforceable conditions, then finished-product testing and bug fixing. Adapt existing UI; update manual only when user workflow changes.

Source-only; no new storage service, secrets, flags, provider operations or migration application. The strict 13D8F serving denial remains in effect in source.
