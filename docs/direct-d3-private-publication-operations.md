# Closed D3 private transaction and publication candidate

## Goal and decisions
Provide actual private transaction bodies and immutable publication records at source level while preserving every hard-off constraint and insert denial. No signed operation registration, credential, external execute grant or live mutation. Existing D2 contracts and D3 ownership rules remain unchanged. Choose the existing D2 single-attempt bookkeeping estimate of 69,632 bytes for the new D3 reserve; it is provisional, not a verified upper bound.

## Cause / before and after
Before: private scope helper and TS ports had no matching SQL operation bodies or durable publication receipt. After: claim, spend, positive observe, stored target and publish have separate closed private bodies with shared scope/attempt helpers. Publication binds reservation, observation, operation and generation through foreign keys, increments visit and submission revisions atomically, and projects the minimal existing proposed receipt. No public access or actual dispatch is possible.

## Architecture
```mermaid
flowchart LR
 S[Closed scope helper] --> C[Claim]
 C --> D[Single durable dispatch]
 D --> O[Positive observation]
 O --> T[Private stored target]
 T -. independent verification .-> P[Atomic publication record]
 C --> H[Private completion reserve]
 D --> H
 O --> H
 P --> H
 H --> Q[Organization reserve aggregate]
```

## General and specific logic
- Exact inactive 63-table pre-state, empty D3 ledgers, owner/RLS and both hard-off constraints. Existing dispatch/observation deny-insert triggers and new publication deny-insert trigger remain. The operation bodies are not callable through any public or signed wrapper; no real user-session can pass the transfer gate.
- Claim allocates a new unique identity only if no attempt exists; spend records a single intent, observation binds the exact attempt/destination/operation/intent and positive generation. Duplicate operations fail, never trigger automatic retries. Stored target is internal. Future signed wrappers must bind exact validated inputs, actor/session, operation-specific proof and independently verified provider evidence. No provider invocation here.
- Publication inserts immutable record, increments unit/visit revisions from exact reservation scope, preserves step revision and returns minimal receipt. SQL compares claimed readback metadata with persisted reservation/observation; this alone is NOT proof of integrity. Future wrapper must bind evidence from independent exact-generation verification. No receipt replay path, attachment retrieval, form-answer integration or visible field completion semantics yet.
- Extend original 51-table logical meter to 52 tables; a fifth private coordination table stores the provisional transfer hold. Attempt insert allocates reserve; dispatch, observation and publication rows consume their exact measured logical charge; publication releases the remaining bookkeeping reserve. No release of physical reservation charge. The prior shared held-attempt budget still retains ALL D3 attempts, including published ones, until a reviewed terminal accounting rule exists. No unknown outcome or timeout release.
- D3 observation now has exact destination FK and checks existing D2 generation/provider-session records under common lock. Symmetric D2-to-D3 uniqueness is still missing; reconcile a shared generation registry before activation. No multipart, recovery or cleanup.
- Target schema 65 tables, 52 metered relations and five reserve tables. Existing scope/usage functions replaced only to add publication attribution; separate reserve trigger does not write used_bytes.

## Steps
1. Add immutable publication and private hold tables, exact observation destination binding, logical meter extension.
2. Add private operation bodies and shared request/attempt helpers, retaining all hard denials and revoked privileges.
3. Reconcile exact signed wrapper inventory and port signature differences (stored-target SQL requires explicit attempt; current TS stored-target port takes request only). Build a trusted internal adapter; do not expose raw claim or observation values.
4. Complete symmetric generation identity, exact publication replay, terminal held-budget reconciliation, form attachment state and sealed destination binding. Review D3 multipart and recovery before release.
5. Complete remaining backend/frontend implementation before consolidated testing. No migration runner or installation in this increment.

## UI and limitations
Reuse current workflow UI and user manual; no filename exposure or user-visible behavior. No test, build, CI, database access, migration, grant, provider operation or deployment. SQL is unexecuted and unverified. Scope and signed proof prerequisites, catalog and permissions, trigger/lock ordering, provisional reserve size, publication replay and evidence provenance remain open. Current hard-off guards mean the implemented bodies cannot execute successful mutations. No end-to-end workflow transfer is claimed.
