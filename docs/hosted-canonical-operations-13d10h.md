# 13D10H — disabled canonical claim, spend and capacity operations

2026-12-10. Predecessor e27bda742de48a2b63017d51ec6249737b1deae4. Production migration acknowledged successful by Supabase; no post-migration verification.

## Goals, decisions and before/after

Before: empty protected ledger/registry and unseeded budgets. After: seven internal invokers (global budget lock/check, claim, authorized spend, durable spend, observation and unknown), two private wrappers and two public invoker definitions for claim and single spend. External EXECUTE withheld; no budget seed, machine issuance, provider access, publication, recovery, cleanup, storage flags or deployment. The consolidated 13D9J remains historical/interlocked. Source provider HMAC now v2 with immutable slot and operation UUID, propagated from single/multipart projections. Existing UI and user manual unchanged.

## Logic and permissions

Global singleton lock precedes canonical context locks and durable attempt/dispatch mutation. Empty budgets deny. Existing canonical context functions lock actual reservation/destination, validate domain rights and physical capacity. No separate quota charge. New claim includes slot_id; composite registry FK excludes alternative object adoption. Legacy multipart checks are manifest scoped; actual legacy credential retirement and historical provider inventory still required. Direct canonical projection reads use narrow columns and existing manifest RLS; legacy applicant attempt row lock has UPDATE(reservation_id) plus WITH CHECK(false); budget row-lock UPDATE privileges cannot change budget values under policy. Dedicated transfer owner only gets ledger state writes, not publication or freeze/cleanup changes. Global aggregation requires all ledger rows internally. No direct external grants. Active staff draft author, revision, exact reservation tuple and slot rechecked before spend, multipart gates rechecked. Observation/unknown primitives require global lock but are not externally reachable; provenance and canonical stored-record integration deferred. Fixed claim/single spend wrappers restore all five context settings. Source HMAC v2 includes slot and generated operation UUID; no v1 fallback. No live ledger history migrated (empty prerequisite).

## Architecture

```mermaid
flowchart TD
 R[Denied public invokers] --> W[Private claim / single spend]
 W --> C[Live canonical context and slot]
 C --> B[Global and destination budget]
 B --> A[Immutable attempt ledger]
 A --> D[Durable one-use dispatch]
 D -. future private observation and publish .-> P[Canonical receipt]
```

## Cause and solution

Missing durable operation functions prevent atomic capacity and one-use authorization. Reuse established domain context locks rather than grant broad canonical writes. Pin slot and operation identity at database and trusted provider boundaries. Keep publication and cleanup unavailable; no false claim of terminal evidence.

## Implementation sequence

1. Install private capacity/claim/spend/observation primitives and inactive claim/spend endpoints; source HMAC updates (this increment).
2. Install remaining exact single/multipart observation, publication, work and receipt wrappers, reconcile owner grants and canonical receipt timestamps; no unsupported destructive release. Existing cleanup-availability gates still unresolved. Inspect actual source compatibility before activation.
3. Resolve machine Auth issuance, hook session visibility, old writers/keys, provider inventory, private durable admission, resource and restore controls, actual destination and budget values. Only enable when enforceable.
4. Finished-product testing and bug fixes at requested checkpoint.

Migration: `talaworks_13d10h_inactive_claim_spend_and_capacity`. Exact accepted SQL: [sql/hosted-canonical-operations-13d10h.sql](sql/hosted-canonical-operations-13d10h.sql). No Google Drive, CI, tests, builds, post-install verification, credential changes, deployment, new hosting infrastructure or manual update. Partial v2 operation installation; no operational-readiness claim.
