# Phase 49D.9 — multipart identifier and canonical dispatch regression

## Baseline and goals
Backend ac22df259fa3b9ca04fb4c667ca20e9b236e8acb, CI 49547375671: both Node versions 626/626, core SQL, later session predicates, enrollment, corrected canonical observation and complete storage accounting, four observed-lock races and billing admission passed. Worker 49547375761 passed. No backup feature. Hosted identifier corrective candidate remains unapplied.

## Cause, decisions and before/after
The prior correction exercised only single-object canonical observation and two storage CHECKs. The same regex defect affected legacy multipart start/evidence and recovery observation, and two multipart CHECKs. Extend the existing isolated rollback fixture with exact historical multipart table definitions and the two replacement CHECK statements from the corrective candidate. Execute actual corrected start/evidence routines, original progress/confirm routines; reject null, empty, overlength and invalid characters, accept 512, reject wrong provider/hash/finish bytes, exact replay and mismatched finish constraints. The legacy finalize state transition is fixture-only; no legacy feature activation. Roll back savepoint to discard retired ledger rows and routines before canonical testing. Extract exact canonical spend and reuse corrected observe on a distinct admitted attempt; drive start, two parts, finish, deny out-of-order/unacknowledged operations and wrong session, exact replay, four acknowledged dispatches, correct stored generation and hold retention. Independent quota audit verifies no change to unresolved attempt reserve. Stored is not published. No new UI, design or user manual changes.

## Architecture
```mermaid
flowchart LR
 M[Reviewed corrected multipart evidence] --> L[Rollback-only legacy fixture]
 C[Canonical spend] --> O[Corrected observe]
 O --> D[Start, part, part, finish]
 D --> S[Stored, not published]
 S --> A[Independent meter audit]
```

## Implementation
1. Extend reusable source extractor with isolated multipart and canonical spend modes; keep catalog baseline inventory separate.
2. Install exact replacement multipart constraints in disposable savepoint; exercise evidence and constraints without actual provider or legacy route.
3. Roll back legacy fixture; drive actual internal canonical spend/observe, exact receipt replay and accounting.
4. Run integrated CI. Next execute corrected recovery observation with real inspection authorization, canonical publication and committed removal functions on their full dependencies. Prepare full corrective migration execution and drift/ACL verification separately; no hosted apply until explicitly approved.

## Limits
CI pending. Internal canonical functions do not prove signed machine wrapper authorization, actual provider response, complete object ledger guards, physical storage usage or publication/removal authorization. Legacy test intentionally omits quota trigger because it isolates retired evidence compatibility and rolls back before metered canonical audit. Recovery observation remains unexecuted. No live data, payments, provider calls, deployment or activation.
