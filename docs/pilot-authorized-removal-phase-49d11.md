# Phase 49D.11 — authorized committed attachment removal

## Goals and verified baseline
Backend 93d3fb3132165dcf3c0d9942725f0992830c6486, CI 49549726448: both Node versions 626/626, all prior core SQL, accounting, enrollment, canonical multipart spend/observe and actual applicant publication/receipt continuity passed. Worker 49549726451 passed. No backup product.

## Cause, decisions and before/after
Earlier cleanup tests used direct synthetic ledger transitions. Extend the actual canonical published applicant checkpoint with reviewed 13D20E removal job schema, request/approve/spend and immutable job trigger; latest 13D20F target, digest, finalization and retained-charge guards. Use existing synthetic binding projection and actual actor, draft and quota routines. Guarded fixture creates NOLOGIN authenticator and uses transaction-local role identities; temporarily grants only request/approval execution to authenticated in this disposable fixture, revokes before administrative dispatch. No real hosted ACL change or production exposure. Test direct release/cleanup denial, legacy exclusion, applicant confirmation and revision, self/foreign approval denial, independent owner approval, repeat approval/spend denial, non-admin spend denial, exact digest conflict, unknown outcome retention and no promotion, then separately roll back the unknown scenario and test matching synthetic observation. Verify simultaneous job/reservation/attempt timestamps, preserved historical receipt, revision increment and replay without duplicate charge. The real provider deletion/absence and writer assurance are not verified; synthetic digest only exercises SQL semantics. No UI or pricing change.

## Architecture
```mermaid
flowchart LR
 A[Applicant request] --> B[Independent owner approval]
 B --> D[Administrative one-use dispatch]
 D --> U[Unknown: retain reservation]
 D --> O[Matching synthetic observation]
 O --> F[Atomic finalization and retained history]
 F --> V[Independent meter and replay audit]
```

## Implementation
1. Extend exact source extractor with removal mode. Reuse exact removal table from reviewed source before initial metering; retain old synthetic accounting assertions.
2. Install actual guards only at new publication checkpoint, explicit private test roles and local request/approval access, then remove access.
3. Run real request/approval/spend/finalization functions; test unknown in nested rollback branch, successful finalization and independent accounting. Parent transaction always rolls back, earlier race path unchanged.
4. Run CI before claiming pass. Next test actual recovery observation and staff-output publication, plus exact hosted correction migration preflight and separate hosted acceptance. Existing UI design and manual unchanged.

## Limits
CI pending. Provider binding projections, absence evidence, writer reference and role claims are synthetic. No signed machine authorization, real provider deletion, physical capacity verification, full migration replay or hosted correction. No live changes, deployment, payments, provider calls or activation.
