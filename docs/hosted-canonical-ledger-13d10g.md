# 13D10G — inactive canonical v2 ledger foundation

2026-12-10. Predecessor 9a472b5a19434d4722b826717b4ec43ccfcff791. Existing production database. Migration acknowledged successful; no post-migration verification.

## Goals and decisions / before and after

Before: retained inactive domain RPCs, zero destinations, applicant/output reservations, transfer attempts or multipart sessions in read-only discovery; no v2 relations. After: five empty RLS relations, immutable object-slot registry, attempt/dispatch history guards, unseeded global/destination budget tables. Four trigger functions only; dispatch/claim/observation/publication/receipt/recovery functions deliberately deferred. No external or operation-owner ledger permissions, machine identity activation, cleanup, provider changes or storage gates. No business rows changed. First submission rejected with SQL syntax error; narrowed second submission to schema and triggers. Old interlocked 13D9J unchanged.

## General and specific logic

Atomic migration requires disabled empty storage, exact installer, no v2 collisions, holds exclusive locks. Registry pins unique object ID, family, reservation, destination and slot; actual new reservations register once; identity fields immutable, registry rows retained after reservation deletion. Composite FK includes slot. Dedicated NOLOGIN trigger owner receives only five registry INSERT columns, schema usage and insert policy. Temporary CREATE/SET removed before commit. All other ledger access owner-only. No history delete/truncate, immutable attempt claim and terminal state/IDs, immutable published receipt, frozen attempts and no cleaned_at transition, one-use dispatch identities and terminal evidence immutability. Budget schema unseeded and no dispatch entrypoints. Administrative DDL/restore and external B2 credentials remain separate boundaries. Empty database is not proof of empty provider inventory.

## Architecture

```mermaid
flowchart TD
 R[Canonical reservations] --> O[Permanent object-slot registry]
 O --> A[Attempt ledger]
 A --> D[One-use dispatch evidence]
 B[Empty global and destination budgets] -. future admission .-> A
 D -. future publication .-> P[Canonical receipts]
```

## Cause and solution

Durable ledger and cross-family object identity missing. Establish protected schema before exposing transfer operations. Include mandatory slot identity now; later claim inserts and provider HMAC must bind slot and operation IDs. No speculative operational grants.

## Implementation sequence

1. Install empty schema and protected history triggers (this increment).
2. Reconcile exact claim, spend, observe, unknown, publication and receipt operations with actual schema, dedicated owner grants, immutable slot and HMAC operation ID, complete JWT restoration. Install only necessary v2 RPCs without external execution. Reconcile cleanup-availability gates without falsely enabling destructive cleanup; independent evidence unresolved.
3. Actual Auth issuance and machine accounts, legacy writer exclusion and provider inventory/credentials, durable admission provisioning, destination budgets, backup/restore and resource envelope before activation.
4. Finish product testing and bug fixes at requested checkpoint. Existing UI, filename privacy and manual unchanged.

Migration: `talaworks_13d10g_inactive_storage_ledger_and_registry`. Exact accepted SQL: [sql/hosted-canonical-ledger-13d10g.sql](sql/hosted-canonical-ledger-13d10g.sql). No Google Drive, CI, tests, builds, post-migration verification, credential changes, deployment or new hosting infrastructure. Partial v2 migration, not finished product.
