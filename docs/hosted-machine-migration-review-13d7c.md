# Hosted advisory classification and machine identity preparation — 13D7C

Status: **REVIEW COMPLETE WITH OPEN PREREQUISITES / NO HOSTED ACTIVATION.** 2026-12-09. Review only; not an executable migration, authorization to provision credentials, or approval to deploy.

13D7B 086b44f3be3e48f82121d890abffeff4f22319ea passed Backend CI 48243804006, Workers 48243803956 and SQL boundary 48243803986. The preceding bounded hosted catalog checks confirmed the 37 ordinary public wrappers. Continue with the exact configured project; retain the existing architecture, user experience and privileges.

## Advisory classification

The four reported advisory categories comprise 31 informational table findings and three warning findings. The two function warnings refer to the same enabled event-trigger helper, not two different functions. SELECT-only catalog inspection confirmed the special event_trigger return type, one enabled attached event trigger and effective anon/authenticated EXECUTE. This is a managed/administrative trigger-context function, not a normal callable application RPC; do not infer an exploitable RPC solely from the linter's EXECUTE observation, or assume that the warning is harmless without checking actual exposure and ownership. No invocation or DDL probe attempted. Review platform ownership, supported revocation path and event-trigger preservation before any approved corrective migration. Keep exact live object identity and ACL evidence private.

All 31 inspected private tables have RLS enabled without policies; FORCE RLS is not enabled. Earlier bounded inspection found no browser relation/column privileges. This is consistent with an intentional private function-mediated boundary, not a request to add permissive policies. Owners and privileged functions may bypass RLS; inspect ownership, transitive authorization, and the non-owner machine access policies. Preserve default denial for ordinary direct table access.

The leaked-password protection warning is a separate Auth hardening issue. Current provider documentation says the feature is available on Pro and higher plans. Project entitlement, actual Auth management settings and owner approval remain unverified. Do not purchase/upgrade or change password policy in this increment. Consider enabling only after plan verification and ordinary Auth behavior review. Do not claim warnings resolved.

References: https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy ; https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable ; https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable ; https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection ; https://www.postgresql.org/docs/17/event-trigger-definition.html ; https://supabase.com/docs/guides/auth/auth-hooks ; https://supabase.com/docs/guides/platform/backups . Supabase changelog markdown was inaccessible; no provider implementation change made.

## Source-derived machine surface and dependency matrix

Nine operation fixture families plus token hook fixture are disposable test designs, never hosted migrations. Extract public GRANT EXECUTE signatures scoped to their terminating statement, deduplicate exact signatures, and group by proposed purpose. No ordinary RPC allowlist expansion.

| Family | Transfer | Cleanup | Required canonical boundary |
| --- | ---: | ---: | --- |
| Base transfer/probes | 6 | 1 | Machine claims/session registry, actor and manifest binding, reserve/claim/record/commit/read |
| Bound cleanup | 0 | 4 | Applicant and output target/finish, exact provider evidence |
| File lifecycle | 5 | 0 | Control/open/form/create/command with existing gates and actor checks |
| Applicant multipart | 5 | 0 | Begin/work/record/lookup/commit, exact attempt and scope |
| Multipart cleanup/recovery | 0 | 5 | Begin/absence/recovery/record/capacity, terminal evidence |
| Staff output transfer | 4 | 0 | Reserve/claim/commit/record, draft scope |
| Released output | 2 | 0 | Page and target scoped to canonical actor |
| Staff multipart | 5 | 0 | Begin/work/record/lookup/commit with staff scope |
| Staff output management | 2 | 0 | Page/command, canonical draft and case revisions |
| Total proposed public machine signatures | 29 | 10 | 39 distinct, not provisioned |

Token hook is a separate private Auth-only interface, not part of the 39. Source GRANT EXECUTE statements for the proposed owner identify 38 distinct direct auth/tw_identity function signatures; read-only to_regprocedure catalog comparison found 37 present. The missing signature is the candidate pure machine-claims predicate, intentionally not installed. Of the present dependencies, 36 are SECURITY DEFINER; the direct function-definition search found zero session_user text matches. This does not establish absence of session_user guards in transitive callees; prior broader schema audit found such guards. Presence is not proof of semantic parity, transitive least privilege, compatibility of caller context, or safe execute grants. No business rows, user accounts, or secret values accessed. Initial extraction crossed semicolon boundaries and generated invalid counts; initial SELECT also had an ambiguous oid reference. Corrected extraction and qualified catalog query produced the bounded results above; discard the first attempt.

## General and specific architecture

```mermaid
flowchart TD
 UI[Existing Pages UI] --> API[Canonical API Worker]
 API --> UA[Existing ordinary user Auth and RPC]
 API --> T[Future narrow transfer identity]
 C[Future independent cleanup service] --> K[Future narrow cleanup identity]
 T --> H[Reviewed Auth hook and private registry]
 K --> H
 T --> R[Purpose-specific public invoker wrappers]
 K --> R
 R --> G[Restricted private guards and owner]
 G --> D[Canonical functions and private data]
 R -. approved execution boundary .-> B[Private B2]
 H -. independent verification .-> W[Protected witness and anchor]
```

Keep the existing public application wrappers, HTTP transport, private database schema and filename privacy. New machine wrapper signatures are fixed, role-specific and reviewed; no arbitrary RPC passthrough, shared service-role fallback, broad schema/table grant, or reuse of existing historical SQL login roles. Auth must preserve ordinary user issuance/refresh behavior; machine identities are distinct from ordinary principals. Database-side authorization uses live registry and sessions, not merely mutable JWT metadata. A source fixture is a behavioral reference, not production SQL.

## Production migration review and rollback requirements

| Stage | Required artifact / stop condition |
| --- | --- |
| 0. Provenance | Exact deployed module/version/settings and rollback artifact; gate state discrepancy resolved before change |
| 1. Administrative evidence | Correct target, plan, Auth hook/signing/session settings, exposed schemas, backups/PITR and independent restore scope; no secret retrieval |
| 2. Dependency closure | All 38 direct signatures and missing predicate reviewed; full transitive call graph, exact owners, function bodies, role membership, grants, table/column privileges and RLS policy requirements |
| 3. Reviewed migration | Separate production-specific change with precondition checks, narrowly scoped non-login owner and purpose roles, deny-by-default registry and exact grants. Explicitly review or split owner responsibilities; no assumption common fixture owner sufficient. Preserve prior ordinary Auth and historical SQL guards |
| 4. Disabled installation | Only if separately approved, transactional schema/role installation with registry disabled, no machine subjects/credentials, gate-off proof, advisor diff and ordinary contract comparison |
| 5. Auth/issuance | Separate approval for hook composition, dedicated machine subjects and credentials. Actual signed role claim, <=300s token lifetime, session and audience verification, role switching and denial evidence. Do not change global expiry merely to satisfy machine contract |
| 6. Execution acceptance | Independent witness protection, actual provider cessation/fencing, scoped B2 key/privacy, hosted resource evidence, bounded isolated synthetic trial |
| 7. Release | Explicit operator acceptance; no release with open H gates |

Rollback is phase-specific, must be reviewed before installation, and must never discard uncertain operation evidence: first stop new work and disable new capability/registry; preserve pending records and quarantine, independently establish cessation before resource reuse. Revoke dedicated sessions/credentials, restore exact reviewed prior hook/settings, remove only newly introduced grants/objects when dependency and evidence retention checks permit. Compare ordinary RPC signatures/ACL and actual ordinary Auth behavior after rollback. No automatic DROP CASCADE, blanket revocation, backup restore into live production, or automatic release.

## Disposition

Before: advisory categories unclassified, machine dependency surface dispersed through fixtures. After: advisory scope and special trigger context established, machine surface and direct signature prerequisites mapped, staged migration/rollback review requirements recorded. No actual migration drafted or applied; necessary ownership/dependency closure and management-plane evidence missing. H1/H5 partial; H2–H4 unresolved, H6 not authorized, H7 not accepted. No actual provider account access or production changes. Existing UI and user manual unchanged.

### 13D7D — bounded transitive dependency and ownership review — 2026-12-09
13D7C 0226a521fd9f8373c94fe5c0cc92fbb373cc0745 passed all workflows. See [transitive authorization review](hosted-machine-dependency-review-13d7d.md). SELECT-only candidate graph from exact roots, catalog edges and qualified lexical references (not complete semantic closure); 109 reachable, 102 definer, four indirect session_user text matches. Four canonical fixture guard replacements require production-specific review. Separate purpose-owner proposal, narrow shared identity guard and exact migration preconditions/regression requirements; no actual ownership transfer or new grants. No production mutation, UI/manual change or deployment. H1/H5 partial, other gates unresolved.

### 13D7H — consolidated machine identity acceptance and operator handoff — 2026-12-09
13D7G 0965127be283be7b84192353b43c7ea21e019bb0 passed Backend CI 48247855388, Workers 48247855398, SQL 48247855464. Verified actual SQL log markers for purpose-separated ownership, exact 122-signature matrix, exact direct data matrix and disabled installation, synthetic token hook and existing domain regressions. See [consolidated machine readiness and operator evidence checklist](hosted-machine-readiness-13d7h.md). L0 local pass only; H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized, H7 not accepted. No new hosted inspection or live mutation in this increment. Next evidence intake, not automatic provisioning or further synthetic layers. Missing management-plane/Auth/backup, serving provenance, independent witness and provider cessation evidence remain hard blockers. UI/manual unchanged.
