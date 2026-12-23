# Phase 49D.8 — PostgreSQL storage identifier compatibility

## Baseline and observed defect
Backend 8f9f1d6fe0ed51bc4e21ab0a220d4063d9057874 CI 49546160843: both Node versions 626/626, billing admission SQL, core authorization, later predicates, sequential quota and enrollment passed; storage accounting failed at first non-null generation write with invalid regular expression: invalid repetition count(s). Worker 49546160841 passed. PostgreSQL regex repetition bounds max 255; prior pattern used 512. Read-only hosted catalog confirmed four CHECK constraints and four stored function bodies containing the same invalid pattern. No hosted records or functions invoked.

## Goals, decisions, before/after
Preserve ASCII letters, digits, dot, underscore, hyphen and 1..512 characters, nullable CHECK behavior, existing authorization and error codes. Replace the unsupported regex bound with explicit length comparison and negated invalid-character class. Review-only candidate pins observed four CHECK definitions and four full function-definition hashes, requires closed database gates and postgres identity, replaces constraints transactionally and uses CREATE OR REPLACE to preserve existing function OIDs, ownership and ACLs. Historical migration sources remain intact; no live schema change. Candidate is generated from reviewed hosted catalog definitions, changing only affected predicates; no production rollout authorization.

Affected constraints: storage_attempts_v2 generation/provider_session and multipart_upload_sessions provider_file_id/finished_generation. Affected routines: storage_observe_v2, multipart_record_started, multipart_record_evidence, recovery_observe_v2. Candidate does not touch unrelated regexes or client-side regex validation.

## Architecture
```mermaid
flowchart LR
 E[Provider identifier] --> L[Length 1..512]
 L --> C[Allowed ASCII character check]
 C --> O[Canonical observation]
 O --> Q[Existing ledger and quota trigger]
 Q --> A[Commit or rollback and replay audit]
```

## Implementation
1. Review hosted catalog only (confirmed four constraints/four functions). Add guarded corrective SQL candidate, not a deployed migration.
2. Correct two constraints in disposable ledger fixture, add boundary checks 1,255,256,512, invalid empty/513/space/slash/newline/non-ASCII, nullable semantics.
3. Extract corrected canonical observation and original budget lock functions into disposable fixture; retain actual accounting and dispatch tables. Test real observation after subscription expiry, reject 513 characters without state changes, accept 512, exact replay without new charge, conflicting replay denied. Continue existing storage accounting and cleanup bookkeeping assertions.
4. Run CI; review full canonical authorization, other three corrected functions and actual multipart CHECK behavior before separately approved hosted migration. No design/UI/manual changes; no backup product.

## Limits
CI pending. Read-only catalog proves affected definitions exist, not observed live failure or fix. Corrected observation runs with synthetic budget and ledger dependencies; no real provider authorization, physical deletion or full hosted migration replay. Other corrected functions and multipart constraints are candidate-only until independently executed. No deployment, hosted migration, credentials or live feature gate changes. 
