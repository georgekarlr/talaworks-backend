# Canonical storage schema dependencies — direct stage-1 consolidation

## Goal and decisions
Preserve the canonical ledger schema sources required by the organization database accounting implementation in the production source branch. Existing identity, user authorization, private object storage, and owner-only capacity contract remain the design. No live migration, billing action, role or grant change, configuration change, or deployment. Existing draft remains a historical reference. Keep final-product test jobs intact but set existing Backend CI and Workers review triggers to manual-only as requested; no intermediate test execution.

## Cause, before and after
The 13D17 accounting preflight expects the canonical storage v2 tables, while stage-1 previously contained the quota SQL without the canonical ledger definitions. The original sequential 13D10G–L files now sit alongside the quota source, with 13D18's held-capacity index. These are exact historical Git blobs, not newly approved migrations. Their role/registry and closed-state assumptions are not yet reconciled to the current user-session architecture. The older machine-account path is historical and must not be activated. Do not execute the consolidated 13D9J alternative in addition to this sequential chain.

## Dependency and implementation map
| Source | Responsibility | Dependency |
|---|---|---|
| 13D10G | Attempt, dispatch, budget and object-identity ledgers | Existing D2 schema and closed historical foundation |
| 13D10H | Canonical claim/observation primitives | 13D10G and its closed role prerequisites |
| 13D10I | Publication/receipt continuity | 13D10H |
| 13D10J | Exact legacy direct-grant retirement | 13D10I and original legacy roles |
| 13D10K | Retained capacity and recovery-job tables | 13D10J |
| 13D10L | Retained-capacity availability guards | 13D10K |
| 13D17 | Logical database accounting, initial baseline, private owner projection | Exact full tenant table catalog and ownership/RLS preconditions |
| 13D18 | Held-capacity index | Canonical attempt ledger |
| Standalone organization capacity projection | Optional owner-only record through existing C2 API | Installed quota baseline, private owner function, compatible current C2 definition |

```mermaid
flowchart TD
 D[Existing D2 domain schema] --> R[Reconcile closed schema and role prerequisites]
 R --> L[Canonical ledger 13D10G-L]
 L --> Q[Logical quota 13D17]
 L --> I[Held-capacity index 13D18]
 Q --> O[Owner-only capacity projection]
 O --> A[Existing organization detail API]
 A --> U[Existing Capacity & Billing card]
```

## Specific logic and remaining implementation
1. Carry the seven exact SQL blobs onto stage-1; do not run them. Original source commit 061cdae4fd9b6907623b73e5d57b55412edda2fc.
2. Reconcile D2 and canonical schema prerequisites against the intended user-session design. The historical 13D10G–L source has dependencies on disabled machine roles and registry, and some internal privileges. Do not create a machine login, register an auth hook, activate a role, or blindly replay historical SQL.
3. Consolidate user-session storage interfaces and schema changes without duplicating the canonical ledger. Preserve the 13D17 strict inventory and RLS checks; resolve any mismatch explicitly, not by removing checks or guessing usage.
4. Complete the owner projection and remaining product integration. All database application and final testing occur at the appropriate integration/release phase. No migration runner is added.

## UI and manual
No UI changes. Use the existing owner-only Capacity & Billing card and user guide on main. No new display terms or filenames.

## Verification
No tests, builds, live schema inspection, database calls or CI manually initiated. The workflow definitions retain their existing jobs and manual dispatch option. Source consolidation does not establish that the schema is installed, that the older SQL chain is compatible, or that the application is deployed.
