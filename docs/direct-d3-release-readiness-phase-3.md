# D3 release readiness — phase 3: persistence foundation rehearsal

## Goals and decisions
Continue from the verified phase 2 model at c43b30866ed63bc5b0b020ee82d8bbf04937602c. Prepare a narrowly scoped relational foundation for review; no operational authority, new grant, signing key, service, migration, data write, or provider action. Because no actual PostgreSQL catalog is available, choose a **rollback-only local schema rehearsal**, not an installable hosted candidate. No UI or manual change.

## Specific cause and source reconciliation
The model's scope key includes organization and binding fingerprint. That is useful for validation but cannot itself prove global physical exclusivity: a changed scope key must not create a second fence for the same object. The existing registry storage_object_identity_v2 has global object_id PK and exact unique (object_id,reservation_kind,reservation_id,destination_id,slot_id); its D3 extension includes workflow. Its org attribution is resolved through attachment_destinations, whose existing composite unique key is (org_id,group_id,id). Managed/BYOS fingerprints are credential-independent, immutable binding records; physical_binding_matches validates registered mode/fingerprint but does not prove absence of external writers. Actual provider object path includes destination UUID and object UUID. Use object_id PK for one scope across bindings and a proposed unique canonical physical-key digest independent of credentials; the future resolver must verify alias identity and every legacy writer. No synthetic object or organization ID is invented.

Existing removal approvals expose exact unique (job_id,attempt_id,org_id,reservation_id,destination_id,provider_id) and (job_id,org_id,operator_id) tuples. Reuse these FKs rather than another job approval. Operator session must still be verified against actual original session and spend before runtime use. Final unspent candidate's meter has 68 allowed tenant relations. Reviewed the seven later owner/admission/serving/discovery/applicant/staff/conversation candidates: none adds tables or replaces either quota function. The final proposed catalog is 81 tables, not an observed database. A four-table rehearsal would be 85 total and 72 metered, with the existing five reserve tables unchanged. Exact source body fingerprints of the two quota functions are checked before replacement (MD5 is only an exact source compatibility marker, not a cryptographic trust boundary).

## Before / after
| Concern | Phase 2 model | Phase 3 relational draft |
|---|---|---|
| Object identity | Scoped string | Global object primary key, existing registry FK and destination tenant/group FK |
| Fencing job | Matching IDs in replay | Unique fence and exact existing D3 approval FKs |
| Operation identity | Unique within review journal | One operation PK across all writer families and cleanup spends |
| Event identity | Contiguous sequence validated by model | Per-object event PK, duplicate operation/kind and fence/kind constraints; sequence gaps still require transactional validation |
| Accounting | No port | Existing meter extended by four direct org_id relations, no reserve consumption |
| Access | Pure code only | RLS, revoked ACLs, immutable history and unconditional insert denial, mandatory rollback |

## Architecture
```mermaid
flowchart LR
 R[Existing global registry] --> S[Immutable physical scope]
 D[Existing destination tenant/group] --> S
 A[Existing removal approval] --> F[One fence per object]
 S --> F
 S --> O[Global operation identities]
 F --> O
 S --> E[Append-only event journal]
 F --> E
 O --> E
 S --> Q[Existing org logical-byte meter]
 F --> Q
 O --> Q
 E --> Q
```

## General / specific logic
Four private proposed relations: workflow_writer_fence_scopes_v1, workflow_writer_fences_v1, workflow_writer_fence_operations_v1, workflow_writer_fence_events_v1. Scope locks the canonical object identity, destination and tenant/group; operation records discriminate writer vs cleanup, bind exact digest and epoch; event shape uses nullable columns only in appropriate combinations, composite FKs link matching scope and operation/fence. A unique operation ID prevents collisions across D2/D3/maintenance permits and cleanup spends within this future ledger. This does not retroactively prove identity coverage of historical operations. The event log stores references to external evidence only; the relational constraints alone cannot enforce transitions or authenticate those references. No projection, event writer, locking function, attestation issuer or cleanup integration is added. All four tables are closed to INSERT even by a trusted caller through existing unconditional review-only triggers; updates/deletes/truncation also denied. Existing quota function bodies are copied from the effective source with only explicit org_id/allowlist additions. No physical capacity or completion reserve change.

## Specific implementation sequence
1. Reconcile source PK/unique keys, actual binding functions, final quota function source and later candidate inventory. Do not treat source counts as installed schema.
2. Prepare local-only rehearsal: require named tw_d3_recovery_review database, Unix socket, PostgreSQL 16, postgres fixture identity, 81-table closed schema, final review constraints, disabled gates and exact quota bodies. Abort on mismatch before proposed DDL. Four new empty relations, no grants, mandatory ROLLBACK; run only in isolated synthetic environment with ON_ERROR_STOP. No production runner registration.
3. Add four source regression cases for local/rollback guard, table protection, relational constraints, and unchanged accounting logic. The SQL catalog checks are still unexecuted. Actual catalog, FK signatures, constraints, trigger types and SQL compilation need PostgreSQL.
4. Next define trusted canonical physical resolver and journal transaction contract. Lock ordering proposal: existing shared budget lock (where required), authoritative destination/registry/tenant/authorization rows, global physical scope row, exact operation and fence rows, append-only event and org quota row; reconcile against actual transaction paths before implementing. No transaction held across provider I/O. Enforce contiguous sequence with serialized compare-and-append, admission versus fence, global identity, exact epoch, spend-before-mutation and session/role checks. No snapshot-based authority or automatic reopen. Plan immutable evidence records and verified token drainage before adding any issuer.
5. Test closure proof, external writer coverage, alias conflicts, cross-tenant and wrong destination, uncertain provider work, duplicate spend, event gaps, concurrent dispatch/fence, rollback, restart and actual storage metering in disposable environment. Resolve 4096-event review cap without dropping any unresolved work; actual persistence/compaction is still open. Independent issuer and all writer/token admission routes must be designed before activation.

## Verification limitations
No full checkout, supported Node toolchain or PostgreSQL available here. Source review only; the four committed Node regression tests are not executed in the project runtime. No database connection, DDL execution, provider request, external key, CI dispatch, deployment or activation. The rehearsal is not an installer. Production remains NO-GO; unchanged UI and user manual.

## Actual source assertion results
Re-fetched the committed SQL at e056fc2bf635c229f4052b517070c3ca9d3b8aee (blob 8947d6097ec8398ce4a38fa10f5eba979d6f322c). Executed equivalent JavaScript source assertions via the available repository tool: local/rollback guard, all four closed relations, composite identity references and exact preservation of both prior quota bodies after removing the new mappings all passed. Meter allowlist contains 72 unique entries. All 11 backend capability flags remain false. Local shell confirms Node v22.16.0; initdb, pg_ctl, psql, Docker and Podman are absent. The committed Node suite and PostgreSQL rehearsal have not been executed. These are source checks, not evidence of relational validity, lock behavior, metering execution or durable fencing.
