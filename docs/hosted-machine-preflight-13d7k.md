# Production migration preflight preparation — 13D7K

2026-12-09. **Review implementation prepared, execution deferred.** Existing Free-tier production target retained. Operator requested automatic CI disabled and routine manual tests deferred until feature completion. The backend and frontend draft branches now retain only manual workflow triggers (backend 0b97053dfe910fb91483e088ab80f5e92298e506; frontend 913ab0a09ba28d3c9a343ce51d311fd19ff28204). Default branches and repository-wide settings were not changed. No tests dispatched in this increment.

## Goals, decisions, before/after

Before: separate hosted audits and disposable fixture matrices, operator dashboard evidence with incomplete exposure list. After: a composable SELECT-only [production preflight review](sql/hosted-machine-migration-preflight.sql) consolidates ordinary RPC contracts, direct dependencies, canonical guard signatures, existing required columns, private relation privilege checks, candidate role/schema/function/policy absence checks, bounded function snapshot digest, and default ACL inventory. The fixed expectations are drawn from reviewed repository sources, not arbitrary live catalog discoveries. No production-specific migration DDL was generated. The query has not been executed or tested in this increment; preserve its draft review status.

## Specific cause and solution

A healthy target and historical migration records cannot prove exact current contract or safe installation. Names may collide, function security/ACLs may drift, default ACLs may expose future objects, and existing columns may be missing. The preflight reports separate bounded checks; any failed check blocks a first-installation review. All passing checks still leave migration_ready=false by design. Do not use a boolean from a partial catalog check as authority to deploy. The SHA-256 snapshot includes selected exact function definitions, owners, config and grants; retain private and compare only in the same reviewed catalog context. It is a drift aid, not a signed source attestation or proof of body safety. No row contents or function bodies returned. Default ACL counts do not model implicit defaults, role inheritance or object-creator policy; each creator must be reviewed.

Expected scope: 37 ordinary RPC signatures, 37 existing direct dependency signatures (the 38th is a proposed helper), four canonical guard signatures, 41 existing relation/column pairs, six proposed roles, 16 proposed policy names. The existing machine fixture registry is excluded from the required-column set because it must not exist for initial installation. Existing ordinary gates are not checked for OFF or changed. Exact column type/constraints, owner rights, full transitive graph, inherited privileges, effective Data API exposure, and runtime behavior still require review. The prior Data API screenshot remains a summary only; no new expanded selections supplied.

## Architecture and implementation sequence

```mermaid
flowchart TD
 S[Reviewed contracts and fixture expectations] --> P[SELECT-only preflight]
 P --> C[Catalog checks and private function snapshot]
 C --> R[Manual management and recovery evidence]
 R --> M[Separately reviewed migration and rollback]
 M --> A[Separate approval before installation]
```

1. Derive immutable expected signatures, guard signatures, columns and candidate object names from the existing reviewed sources.
2. Run the preflight only as an authorized read-only review at the later verification checkpoint; privately record failures, default ACL scope and fingerprint. No application RPC calls.
3. Reconcile the actual Data API schema/function selections and default exposure setting; preserve ordinary API behavior.
4. Review all canonical function bodies, transitive privileges, actual Auth management and recovery evidence; no global token changes or new hooks until approved.
5. Prepare production-specific migration and rollback only after exact source/target baseline and recovery are reviewed. Do not copy fixture SQL to production; no destructive operations or capability activation. Direct production preference does not waive unresolved recovery/cessation requirements.
6. Preserve disabled registry and new capability gate until actual hosted signed identity and all execution/recovery evidence is accepted.

Existing UI, filename privacy and user manual unchanged. This increment is code preparation only, not a production migration or deployment. L0 historical local pass; new preflight untested. H1/H5 partial, H2/H4 open, H3 blocked, H6 not authorized, H7 not accepted. No new hosted observations, settings changes, backup or credential creation.

### 13D7L — inert machine identity foundation preparation — 2026-12-09
See [disabled foundation review](hosted-machine-foundation-13d7l.md). New forward and empty-foundation rollback SQL drafts define six restricted roles and private empty RLS registry with disabled default, no machine grants/subjects/functions/Auth changes. Both contain an unconditional review interlock and terminal ROLLBACK; not migrations. Explicit scoped ACL/membership assertions and RESTRICT-only rollback design, never-activated condition, no data recovery claim. New drafts unexecuted/untested per deferred testing workflow. H1/H5 partial, H2–H4 open/blocked, H6 unauthorized, H7 not accepted. No live mutation or UI/manual change.
