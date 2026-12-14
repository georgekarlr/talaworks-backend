# D3 release readiness — phase 9: credential lineage persistence rehearsal

## Goals and decisions
Continue from a4287a4a2244c44aab89621fa9f8220458bdc914. Prepare a single-transaction rollback-only relational extension of Phase 3, not an installable migration. Preserve the existing Phase 3 standalone file and its exact DDL and quota body changes. Six additional empty relations live in a separate review schema. Do not create an authority, change credentials, enable gates or run SQL against real tenant data.

## Specific cause and before / after
Phase 8 only replays one synthetic namespace in memory. It cannot enforce global identity across namespaces, tenant/destination membership, persistent credential ancestry or joins to the exact object-operation ledger. Propose a conservative provider account/bucket equivalence domain rather than tenant/prefix/key-specific namespace identity: prefixes can overlap and credential reach may be broader than the application destination. The resolver is still external and unverified. A single destination maps to one namespace, one global object maps to one destination scope, and one multipart session digest maps to exactly one namespace/object. Real namespace exclusivity and physical alias detection remain release blockers. No raw credential or provider coordinates are persisted.

| Concern | Before | Proposed relational foundation |
|---|---|---|
| Namespace | Supplied digest | Global digest key + explicit resolver reference |
| Destination | External | Tenant/group/destination FK and namespace membership |
| Object | Per-model map | Global object/physical digest uniqueness and exact Phase 3 scope FK |
| Session | Per-model map | Global logical session digest and composite object link |
| Root / descendants | In-memory ancestry | Global ID, role/root/parent-kind FKs and exact operation/target shape |
| History | In-memory replay | Namespace sequence PK, duplicate-event and single barrier constraints |
| Accounting | Unresolved | No arbitrary org debit for shared namespace overhead |

## Architecture
```mermaid
flowchart LR
 N[Global namespace] --> D[Destination membership]
 D --> O[Object membership]
 R[Phase 3 object scope] --> O
 O --> S[Logical multipart session]
 N --> L[Root and descendant nodes]
 S --> L
 P[Phase 3 writer operation] --> L
 L --> E[Namespace event journal]
 N --> E
```

## General / specific logic
- Use a checked exact copy of the Phase 3 rollback-only foundation (parent blob 8947d6097ec8398ce4a38fa10f5eba979d6f322c), replacing only its final rollback marker with the Phase 9 extension and mandatory final rollback. This keeps actual parent FK targets in the same transaction rather than requiring preinstalled candidate tables. Named synthetic local PostgreSQL 16 database, Unix socket, postgres fixture identity, 81 baseline candidate tables, closed gates and exact source quota-body checks remain inherited. No existing Phase 3 file or hosted SQL is edited. Separate review schema must be absent before use.
- Six proposed tables: namespaces, destinations, objects, sessions, nodes, events. Two additional unique constraints on the Phase 3 proposed object scope and operation tables supply exact composite FK targets. Namespace can span tenant destinations; global namespace and root/record identities are not scoped by tenant or key generation. Provider account/bucket equivalence and actual credential scope still need trusted mapping; digest equality is not proof of exclusivity. A logical multipart session digest must be bound to actual existing session/attempt and provider identity by a future resolver. No fabricated object links for namespace-only account/bucket issuance.
- Unified node PK shares root and descendant ID space across namespaces. Self-referencing FKs pin root, namespace, role and parent kind, with strict operation/target shapes. Part uploads must match parent part-token object and session. Part-token and writer nodes share exact operation ID, object, tenant, request digest and writer class with Phase 3 ordinary writer operation rows; cleanup spend remains distinct. Phase 2 bucket-token object events must later be reconciled through namespace evidence, not fabricated object permits. Cross-ledger ID disjointness for namespace-only nodes, actual surface/role auth and request digest semantics are still unresolved. Node shape cannot prove historical parent existence before admission; future transactional replay must validate event order and consistent parent state. Evidence digests are unverified references. One append-only sequence and one namespace barrier, no closure authority or reopening.
- Every new table is protected by RLS, revoked ACLs, unconditional insert denial and immutable history triggers. Catalog assertion checks all six, no policies and no nonowner grants. No new runnable functions or grants. The proposed four object-journal tables remain covered by existing meter mappings. Shared namespace cost cannot safely be charged to an arbitrary tenant: the six review relations are outside tw_identity and unmetered, empty and rolled back. This is an explicit unresolved infrastructure accounting/retention decision, not a production quota bypass. Source-derived inventory: 81 baseline, 85 with Phase 3, plus six separate review relations = 91 proposed relations in combined rehearsal; no installed catalog is claimed.
- Lock protocol proposal for future transaction: acquire existing storage_lock_budget_v2 first for shared-ledger changes; resolve and lock all potentially overlapping namespace identities in stable digest order before object scopes; for new namespace resolve against a durable authoritative account/bucket registry under a shared creation lock, not an absent-row lock. Follow actual domain authorization/reservation/destination/registry lock order under budget lock; then exact scope, session, key ancestry and operation rows in deterministic order. Insert paired object and namespace events and metering in one atomic transaction. Verify both fresh heads and complete lineage; barrier versus admission/dispatch, rotation, and late issuance must serialize. Do not hold DB lock across provider I/O. Ambiguous commits/mutations remain held; no automatic retry or permit reuse. Actual lock graph, completeness, namespace overlap resolver, accounting and provenance are not verified. Do not interpret this lock proposal as proven deadlock-free.

## Step-by-step next implementation
1. Run the closed combined catalog rehearsal in the supported isolated PostgreSQL 16 fixture with ON_ERROR_STOP and verify rollback. Validate actual FKs, generated-column constraints, RLS/ACLs and trigger function signatures. Do not register in production migration sequence.
2. Resolve provider-wide scope equivalence and existing credential custody, stable key IDs and old credential generations. Determine infrastructure accounting and bounded retention for global records, plus tenant-owned row attribution and reserve policy. Never discard unresolved lineage.
3. Define a pure joined review of namespace/object journals, one-to-one linked operation identities, exact session/provider resolution, coherent dispatch and closure, cross-journal completeness and barrier epoch. Review namespace-wide service impact and exact D3 cleanup exception separately; no live namespace shutdown.
4. Prepare synthetic parallel transaction cases for namespace barrier vs issuance/dispatch, shared-key rotation, absent namespace creation, alias/tenant collisions, paired journal rollback, late issuance and descendant closure. Reconcile with phase 3 and 5 PostgreSQL tests. Actual authority, independently authenticated evidence and complete provider/writer coverage remain prerequisites.

## Verification and limitations
Five new static regression cases prepared. Source assertions verify exact Phase 3 prefix, one rollback boundary, six closed private relations, composite joins and unchanged existing accounting. No PostgreSQL catalog, SQL execution, real lock testing or provider verification is available. Tests are source-only, not proof of relational validity. No production data, migration, credentials, provider requests, or deployment. All eleven capability guards remain disabled. Existing UI and user manual unchanged. Release NO-GO.

## Executed source audit
Re-fetched combined rehearsal at b97ce2d173f6f3cb704c8414c925bc3582897378 (blob 61f9044cd504f632cad9567318d984938a282f67) and Phase 3 source (blob 8947d6097ec8398ce4a38fa10f5eba979d6f322c). Executed all five equivalent JavaScript source assertions against the committed contents: exact prefix and rollback; six protected private relations; namespace/destination/object/session identity; root/parent/operation/event joins; unchanged quota mapping. All passed. The committed Node test file (blob 8eb7da723c5632b893d3f189071b53aa35ccdccb) was prepared but not executed in this environment. Local shell confirms Node v22.16.0, UID 0, and no initdb, pg_ctl or psql on PATH. No database connection or SQL compilation. All eleven capability flags remain false. These static checks cannot certify FK validity, lock behavior, authenticated lineage or accounting correctness.
