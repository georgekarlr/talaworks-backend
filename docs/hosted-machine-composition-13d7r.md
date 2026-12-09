# 13D7R — staged production composition and reversal inventory

2026-12-09. Development-first; existing Free-tier production target only. No separate environment, automatic CI, routine tests or live verification in this increment. Defer product testing to the completed-product milestone and address defects when found. This is a source composition record, not an executable migration, a deployed feature, or acceptance evidence. Prior source checkpoint: 7a29cbfcad3f0a77606cdb24ab846688a762765c (13D7Q).

## Goals, decisions, before/after

Before: independent 13D7K–Q SQL review drafts with local transaction boundaries, unconditional aborts and final rollback. After: one ordered composition contract and a source-derived reversal inventory. Keep each phase composable and isolated. Do not concatenate the drafts or strip their interlocks. Preserve existing ordinary Auth, legacy SQL-login checks, canonical ownership, file privacy, UI and user manual. No new infrastructure or paid service.

## Forward composition

| Order | Phase | Source | Dependency / output |
|---|---|---|---|
| 0 | K | [Preflight](sql/hosted-machine-migration-preflight.sql) | Later bounded catalog evidence; not executed now |
| 1 | L | [Inert foundation](sql/hosted-machine-inert-foundation-draft.sql) | Six NOLOGIN roles, private namespace, empty disabled registry |
| 2 | M | [Guard](sql/hosted-machine-identity-guard-draft.sql) | L; three private predicates/guards, narrow read grants; no issuer pin |
| 3 | N | [Hook](sql/hosted-machine-token-hook-draft.sql) | L/M; inactive hook, no Auth-admin invocation or registration |
| 4 | O | [Binding helpers](sql/hosted-machine-operation-bindings-draft.sql) | L/M/N; five helpers and owner-specific dependency grants |
| 5 | P | [Operation RPCs](sql/hosted-machine-operation-rpcs-draft.sql) | O; 37 private operations, 39 inaccessible public wrappers |
| 6 | Q | [Canonical adapters](sql/hosted-machine-canonical-adapters-draft.sql) | M/O/P; four replacements preserving legacy guards, canonical owners and ACLs |

Keep future approved artifacts versioned and sequential; each must specify its predecessor state and own exact grant changes. Keep draft transaction-local temporary names separate. Do not reuse the historical disposable fixture SQL as deployment SQL. The provider's signed machine-role/expiry behavior remains unresolved. This record does not grant caller access, pin an issuer, install a hook, change a runtime gate or create a user.

```mermaid
flowchart TD
 K[Deferred catalog and recovery checkpoint] --> L[Inert foundation]
 L --> M[Private machine guard]
 M --> N[Inactive token hook]
 N --> O[Private operation bindings]
 O --> P[Inactive RPC families]
 P --> Q[Canonical compatibility]
 Q -. separate acceptance .-> A[Future signed machine admission]
 U[Existing ordinary Auth and legacy SQL role] --> C[Canonical business operations]
 Q -. preserves legacy branch .-> C
 A -. only after release conditions .-> C
```

## Specific cause and solution

SQL dependencies cross phase boundaries, and ACL grants may overlap with existing privileges. Blind concatenation or broad revocation could break existing sign-in, canonical authorization or ordinary file access. The forward order above keeps each ownership boundary intact. Reversal is in strict reverse order and is only a prospective procedure for independently established never-activated objects. Empty tables alone do not prove never-use. Do not remove active identities, storage evidence, or business records. Do not use CASCADE, DROP OWNED, blanket grants/revokes, or IF EXISTS to suppress unexplained drift.

For any eventual installation, privately record per-phase exact object fingerprints and before/after ACL deltas (grantor, grantee, object identity, privilege, grant option and policy definition); the statements below are the intended forward grant inventory, not proof of a newly introduced grant. Only reverse an actual recorded delta. Existing implicit PUBLIC privileges, inherited grants, pre-existing shared grants and any additional approved canonical-owner helper grants require separate treatment. No automatic inverse grant generator or executable rollback is supplied.

## Reversal sequence

1. Q: restore the four canonical definitions in reverse order using the [restoration review draft](sql/hosted-machine-canonical-adapters-rollback-draft.sql); remove only separately recorded helper-grant additions. Do not remove helpers while canonical adapters still depend on them.
2. P: remove the public wrapper definitions first, then private operations, in reviewed dependency order; remove the added multipart policy and only recorded P grant deltas. Preserve ordinary RPCs and the canonical domain.
3. O: remove binding helpers in order lifecycle_preflight, require_output_reservation, require_reservation, bind_actor, bind_manifest, after later dependencies are absent; remove O policies and grant deltas, including private guard access only if introduced by O.
4. N: remove the inactive hook definition, its three policies and recorded N grant deltas. If it was ever registered, this never-activated path is invalid; provider configuration, sessions and cessation need a distinct approved recovery procedure.
5. M: remove machine_ok, machine_claims_ok and attachment_http_claims_match in that order, then the four M policies and recorded grant deltas. Preserve ordinary auth.jwt privileges.
6. L: use the [empty-foundation rollback review](sql/hosted-machine-inert-foundation-rollback-draft.sql) only for never-activated foundation after all later objects and external dependencies are removed. RESTRICT-only removal; no business data or evidence changes.

## Exact source-derived reversal inventory

These are authoring references, not catalog results; no SQL was executed. P signatures are extracted from the pinned CREATE FUNCTION declarations; the remaining explicit definitions follow their respective source drafts.

### P public wrapper signatures (remove before private operations)

- `public.tw_attachment_http_staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)`
- `public.tw_attachment_http_staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)`
- `public.tw_attachment_http_staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)`
- `public.tw_attachment_http_staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)`
- `public.tw_attachment_http_staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)`
- `public.tw_attachment_http_staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)`
- `public.tw_attachment_http_staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)`
- `public.tw_attachment_http_released_output_target(uuid,uuid,jsonb,uuid,uuid)`
- `public.tw_attachment_http_released_output_page(uuid,uuid,jsonb,uuid,uuid,integer)`
- `public.tw_attachment_http_output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text)`
- `public.tw_attachment_http_output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)`
- `public.tw_attachment_http_output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer)`
- `public.tw_attachment_http_output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text)`
- `public.tw_attachment_http_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)`
- `public.tw_attachment_http_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)`
- `public.tw_attachment_http_multipart_recovery_target(uuid,uuid,text,text)`
- `public.tw_attachment_http_multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)`
- `public.tw_attachment_http_multipart_cleanup_begin(uuid,uuid,text,text)`
- `public.tw_attachment_http_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)`
- `public.tw_attachment_http_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)`
- `public.tw_attachment_http_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)`
- `public.tw_attachment_http_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)`
- `public.tw_attachment_http_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)`
- `public.tw_attachment_http_file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb)`
- `public.tw_attachment_http_file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid)`
- `public.tw_attachment_http_file_form(uuid,uuid,jsonb,uuid,uuid)`
- `public.tw_attachment_http_file_open(uuid,uuid,jsonb,uuid,uuid,integer)`
- `public.tw_attachment_http_file_control(uuid,uuid,jsonb,uuid,uuid)`
- `public.tw_attachment_http_cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text)`
- `public.tw_attachment_http_cleanup_output_target(uuid,uuid,text,text)`
- `public.tw_attachment_http_cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text)`
- `public.tw_attachment_http_cleanup_applicant_target(uuid,uuid,text,text)`
- `public.tw_attachment_http_cleanup_probe()`
- `public.tw_attachment_http_transfer_probe()`
- `public.tw_attachment_http_read_target(uuid,uuid,uuid,jsonb,uuid)`
- `public.tw_attachment_http_commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)`
- `public.tw_attachment_http_record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text)`
- `public.tw_attachment_http_claim(uuid,uuid,uuid,jsonb,uuid,integer)`
- `public.tw_attachment_http_reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)`

### P private operation signatures

- `tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)`
- `tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)`
- `tw_attachment_http_private.staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)`
- `tw_attachment_http_private.staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)`
- `tw_attachment_http_private.staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)`
- `tw_attachment_http_private.staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)`
- `tw_attachment_http_private.staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)`
- `tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid)`
- `tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer)`
- `tw_attachment_http_private.output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text)`
- `tw_attachment_http_private.output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)`
- `tw_attachment_http_private.output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer)`
- `tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text)`
- `tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)`
- `tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)`
- `tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text)`
- `tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)`
- `tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text)`
- `tw_attachment_http_private.multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)`
- `tw_attachment_http_private.multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)`
- `tw_attachment_http_private.multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)`
- `tw_attachment_http_private.multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)`
- `tw_attachment_http_private.multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)`
- `tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb)`
- `tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid)`
- `tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid)`
- `tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer)`
- `tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid)`
- `tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text)`
- `tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text)`
- `tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text)`
- `tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text)`
- `tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid)`
- `tw_attachment_http_private.commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)`
- `tw_attachment_http_private.record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text)`
- `tw_attachment_http_private.claim(uuid,uuid,uuid,jsonb,uuid,integer)`
- `tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)`

### O binding signatures

- `tw_attachment_http_private.lifecycle_preflight(uuid[])`
- `tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid)`
- `tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid)`
- `tw_attachment_http_private.bind_actor(uuid,uuid)`
- `tw_attachment_http_private.bind_manifest(jsonb,boolean)`

### N hook signature

- `tw_attachment_http_private.issue_machine_claims(jsonb)`

### M guard signatures

- `tw_attachment_http_private.machine_ok(text)`
- `tw_attachment_http_private.machine_claims_ok(text,jsonb)`
- `tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint)`

### P policies

- `http_owner_multipart_read ON tw_identity.multipart_upload_sessions`

### O policies

- `http_owner_registry_read ON tw_attachment_http_private.registry`
- `http_owner_users_read ON auth.users`
- `http_owner_sessions_read ON auth.sessions`
- `http_owner_principals_read ON tw_identity.principals`
- `http_owner_reservations_read ON tw_identity.attachment_reservations`
- `http_owner_gate_read ON tw_identity.data_intake_gate`
- `http_owner_output_draft_read ON tw_identity.approval_output_drafts`
- `http_owner_output_reservation_read ON tw_identity.approval_output_reservations`

### N policies

- `http_hook_registry_read ON tw_attachment_http_private.registry`
- `http_hook_users_read ON auth.users`
- `http_hook_principals_read ON tw_identity.principals`

### M policies

- `http_guard_registry_read ON tw_attachment_http_private.registry`
- `http_guard_users_read ON auth.users`
- `http_guard_sessions_read ON auth.sessions`
- `http_guard_principals_read ON tw_identity.principals`

## Forward grant inventory for later delta-based reversal

Temporary CREATE privileges in the forward files are intentionally omitted here: they are granted and revoked inside each phase, not intended persistent deltas. Review exact actual grantor and effective access later.

### P grants

- `GRANT EXECUTE ON FUNCTION tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_claim_attachment(uuid,uuid,integer) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.record_attachment_stored(uuid,uuid,uuid,text) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_attachment_read_target(uuid,uuid) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text) TO tw_attachment_http_cleanup_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text) TO tw_attachment_http_cleanup_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text) TO tw_attachment_http_cleanup_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text) TO tw_attachment_http_cleanup_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_file_control(uuid,uuid,uuid[]) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[]) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_file_form(uuid,uuid,uuid[]) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[]) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[]) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.multipart_begin_cleanup(uuid,uuid,text,text) TO tw_attachment_http_cleanup_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) TO tw_attachment_http_cleanup_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.multipart_recovery_target(uuid,uuid,text,text) TO tw_attachment_http_cleanup_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) TO tw_attachment_http_cleanup_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) TO tw_attachment_http_cleanup_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.record_output_stored(uuid,uuid,uuid,text) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_released_output_page(uuid,uuid,integer) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_released_output_target(uuid,uuid) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.require_staff_output_transfer() TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.service_staff_output_command(uuid,integer,jsonb) TO tw_attachment_http_owner;`

### O grants

- `GRANT USAGE ON SCHEMA tw_attachment_http_private,tw_identity,auth TO tw_attachment_http_owner;`
- `GRANT USAGE ON SCHEMA tw_attachment_http_private,tw_identity TO tw_attachment_http_cleanup_owner;`
- `GRANT EXECUTE ON FUNCTION tw_identity.actor(),tw_identity.physical_binding_matches(uuid,text,text),tw_identity.runtime_destination_configured(uuid) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_attachment_http_private.machine_ok(text),tw_attachment_http_private.machine_claims_ok(text,jsonb) TO tw_attachment_http_owner;`
- `GRANT EXECUTE ON FUNCTION tw_attachment_http_private.machine_ok(text) TO tw_attachment_http_cleanup_owner;`

### N grants

- `GRANT USAGE ON SCHEMA tw_attachment_http_private,auth,tw_identity TO tw_attachment_http_hook_owner;`

### M grants

- `GRANT USAGE ON SCHEMA tw_attachment_http_private,tw_identity,auth TO tw_attachment_http_guard_owner;`
- `GRANT EXECUTE ON FUNCTION auth.jwt() TO tw_attachment_http_guard_owner;`

## Implementation sequence and release boundary

Continue the source implementation of the remaining hosted machine issuance and Worker integration contracts before routine testing. Preserve the existing production target and default-deny machine boundary. At the finished-product checkpoint, the previously documented unresolved recovery, provenance, API exposure, provider cessation, signed issuance, authorization and resource prerequisites must be resolved before enabling new production capabilities; they are not routine bug-fix tests. Do not describe a draft as installed or a gate as accepted. No tests/CI run, live verification, credentials, migration, deployment, activation or user-facing change in this increment. UI and manual unchanged. H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted.
