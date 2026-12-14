# D3 release readiness — phase 23: registry coverage and checkpoint manifest composition

## Goals and decisions
Continue from 4a8fea5a76d8c7116a2a50945713d2e1c1ea9acc. Reconcile exact supplied global allocation ledger against the union of namespace and object transaction inventories, derive fixed membership and manifest references, and prepare offline composition with full joined replay and pinned signature verification. Keep all operational paths disabled. This is an inactive review, not a global allocator or durable checkpoint transaction. Choose conservative exact coverage (no unexplained allocations), stable identity bindings separate from mutable observation evidence, and deny reserved-but-unused operations until an explicit reservation state is designed.

## Cause / before and after
Phase 22 validates global ledger shape and a signed manifest but does not derive every registry entry from the Phase 21 inventory. A structurally valid registry could omit an unresolved attempt or include unrelated allocations. A separately supplied manifest could fail to bind actual physical membership.

| Concern | Before | Review change |
|---|---|---|
| Registry | Shape and prefix review | Exact derived allocation coverage |
| Receipt / outcome identity | Collision review | Stable identity digest, evidence pinned by inventory |
| Membership | Signed supplied digest | Derived sorted identity and physical bindings |
| Unresolved submission | Separate inventory | Required attempt allocation |
| Namespace omission | Signed manifest check | Exact union across supplied namespaces |
| Joined digest | Supplied manifest | Prepared composition derives from full joined replay |

## Architecture
```mermaid
flowchart LR
 J[Supplied joined snapshot and both lanes] --> I[Reviewed reference allocations]
 J --> L[Projection chronology and credential lineage]
 L --> C[Derive expected global allocation set]
 I --> C
 R[Supplied global registry] --> E[Exact set and binding reconciliation]
 C --> E
 J --> F[Full joined inventory replay]
 E --> M[Derived namespace manifests]
 F --> M
 M --> V[Pinned offline signed checkpoint review]
 V --> D[References only / execution disabled]
```

## General and specific logic
- Phase 21 review now additionally returns immutable attempt-commit, nonalias receipt, handoff and provider-outcome allocation references, derived from the same validated observation loops. Attempt binds proposal digest and operation owner; handoff binds handoff digest and attempt owner. Receipt and outcome allocation digests bind identity and its owning proposal/handoff, not mutable/conflicting evidence. Full raw observation history remains in inventory digest; repeated same-ID conflicting evidence must not reallocate the ID or disappear. Own attempt/commit/receipt alias preserved.
- Coverage core snapshots bounded decoded inputs, reviews Phase 18 projection chronology, Phase 8 namespace lineage and Phase 21 inventory references. Derive namespace allocation, exact physical object allocation for every member (including empty journals), roots, nodes, barrier, object fence, independent journal commits and all inventory allocations. Admit/dispatch/uncertain require exact committed attempt coverage; use synthetic shared UUID. Domain-separated digest of canonical event for root/node/barrier/fence, independent commit digest, physical canonical digest for object. Require node physical reference matches supplied membership. All owner IDs must appear in expected set. Review global registry with Phase 22, then exact equality of UUID, domain, namespace, owner and binding digest across union of supplied snapshots; missing/extraneous allocations denied. Fixed membership digest binds sorted object ID, identity digest and physical digest plus namespace/revision. Counts, chronology and inventory head derived. Core is partial reference coverage, not complete object state or committed proposal verification: full Phase 21 lane replay required, and unknown/rejected new-operation proposals whose operation has no admitted node are held, not discarded or retried. Actual global registry allocation chronology relative to commit chronology, membership provenance, canonical physical alias resolution, historical snapshot prefix retention and reserved-unused identity handling remain unresolved.
- Prepared full composition reuses one snapshot, derives physical bindings and empty identity digests from joined identities, runs full paired/namespace review, reconciles global registry, adds joined digest from replay to manifests and verifies Phase 22 signed checkpoint against them and exact registry head/count. No signing or trusted head storage. Full composition not executed or typechecked because joined dependency chain unavailable; signature verification already tested separately in Phase 22. Neither core nor composition establishes authenticated evidence or operational permission.

## Durable checkpoint and atomic rotation transaction design (not SQL implementation)
1. Establish a separate disposable PostgreSQL 16 fixture with immutable global UUID claims, physical uniqueness, owner foreign keys, immutable per-stream checkpoint revisions, mutable singleton high-water row constrained to exact current revision/digest, and immutable rotation groups. Start with synthetic test-only namespace registry and no application schema. No production signer, DB connection, credentials or app writes.
2. Allocate under a shared budget/registry lock, then lock stream and namespace rows in a single documented stable order. Reserve all new identities, compare expected high-water and namespace journal heads, reject stale predecessor or membership mismatch. Compare exact current coherent snapshot reference with independently verified candidate; append immutable checkpoint revision and CAS high-water in the same transaction. No network or signing inside DB transaction. A signer must verify coherent committed inputs outside this transaction; publication must recheck unchanged state. Signature verification and key provenance cannot be replaced by a SQL digest.
3. Model rotation as one immutable rotation identity and two exact retirement/registration projections under the same lock and transaction; both required by deferred constraint, no post-barrier rotation, preserve old root and descendant records. No automatic retry after unknown commit. Read-only exact rotation/checkpoint lookup; missing record remains unknown.
4. Prepare competing identity allocations across namespaces, stale checkpoint CAS, two publishers with one winner, conflicting rotation and barrier, old-root send boundary, rollback after first projection, aborted checkpoint publish, and controlled restart with fsync/synchronous_commit. Verify actual lock waits, exact errors, meter and no residue. No SQL fixture yet; implement only after resolving pending integration verification and actual PostgreSQL environment. No assertion that persistence/atomicity works.

## Verification and release
Executed 72 isolated tests on Node v22.16.0: 63 prior regressions rerun plus nine registry coverage cases, zero failures. Strict standalone TypeScript 5.8.3 no-emit passed on isolated modules and tests. New tests cover exact coverage, missing/extraneous/substituted allocations, unresolved attempt retention, missing namespace/attempt, unsupported unused operation, empty member physical aliases across namespaces, conflicting evidence preserving identity, paired writer membership/attempt binding. Fixed overly narrow test fixture typing before final verification. Local exact tested blobs: cross-lane bc03cdfc7096a6d849ad3758ab3ea65666369f58, coverage b944db49102e2d8c49c63815ca62abe1fc72dada, tests d5f70982050aea958b63e069bc55d316e0b4f730. Full composed checkpoint review untested; no full supported project build, Node below minimum 22.18.0; direct repo DNS blocked, UID 0 and PostgreSQL tools unavailable. No SQL DDL, actual concurrency, rotation transaction, restart or durable high-water mark tested/implemented in this increment. All eleven capability flags remain false. Existing UI and manual unchanged. No live migration, deployment or provider request. Release NO-GO.
