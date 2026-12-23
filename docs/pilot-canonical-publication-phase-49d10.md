# Phase 49D.10 — canonical applicant multipart publication

## Goals and verified baseline
Backend 6fcca11a62d8ca71f9f183ef580e3eff5767bc2f, CI 49548737310: both Node versions 626/626, core SQL, storage accounting, corrected multipart start/part/finish evidence, canonical spend/observe, observed-lock concurrency and billing admission passed. Worker 49548737198 passed. Hosted identifier correction remains unapplied. No backup product.

## Cause, before/after and decisions
Previously canonical work ended stored but unpublished; the accounting fixture separately wrote a synthetic publication record. Continue from the actual canonical stored multipart attempt, install reviewed applicant context, commit, multipart publication, current-live and receipt routines. Use actual native actor, current draft/revision, planning and multipart gate predicates, actual commit and quota trigger. Expand reservation columns before the first metered rows (no schema-change drift). Minimal rule/plan records and two narrowly scoped fixture binding functions model provider configuration, not physical provider proof. Do not install staff-output branch dependencies or expose any private RPC. Test unpublished receipt null, direct authenticated private call denial, wrong session/bytes/binding/stale revision denial, actual multipart publish after paid-term expiry, exact redacted receipt, synchronized commit timestamp, revision increment, release only unused completion reserve, preserve physical reservation and independent unresolved attempt hold. Verify repeat publish denied, exact receipt recovery without charge, foreign attempt receipt denied and independent meter sums. Actual reservation expiry remains enforced. No runtime source or product behavior change.

## Architecture
```mermaid
flowchart LR
 S[Canonical stored attempt] --> C[Actual scope and revision context]
 B[Synthetic binding projection] --> C
 C --> P[Actual publication and commit]
 P --> R[Redacted receipt and revision]
 P --> Q[Quota trigger releases unused hold]
 R --> A[Idempotent receipt lookup]
 Q --> A
```

## Implementation
1. Extend reusable extraction with publication mode, preserve prior baseline inventory.
2. Expand minimal reservation fixture and add guarded publication continuation after multipart tests, use real application SQL with fixture-only configuration.
3. Test actual negative and positive paths and independent counter/receipt verification in the original rollback transaction; retain existing race path.
4. Run backend CI. Next extend actual single/staff publication, corrected recovery observation and authorized committed removal with full dependencies. No user manual or UI design changes.

## Limits
CI pending. Applicant multipart branch only; actual signed machine authorization, physical binding validation, provider readback, full rule/plan trigger inventory, removal and recovery authorization not established. No actual provider, payments, live data, hosted schema changes, production deployment or activation. 
