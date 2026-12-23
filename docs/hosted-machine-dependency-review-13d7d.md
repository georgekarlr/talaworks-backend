# Transitive authorization and function ownership review — 13D7D

Status: **BOUNDED DEPENDENCY DISCOVERY COMPLETE / MIGRATION NOT ACCEPTED.** 2026-12-09. Review only. 13D7C 0226a521fd9f8373c94fe5c0cc92fbb373cc0745 passed Backend CI 48244646197, Workers 48244646967 and SQL 48244646195.

## Goals and findings

Before: direct owner-grant signature inventory (38 expected, 37 present), purpose roles proposed but shared fixture owner. After: bounded recursive discovery of candidate indirect dependencies, aggregated owner/privilege observations, four fixture guard changes identified and purpose-separated production design recommended. No application function invoked and no live state changed.

Use exact direct root signatures and candidate edges from pg_depend plus schema-qualified lexical function references in pg_proc.prosrc within tw_identity and auth. Include every matching overload; UNION deduplicates recursion. Reproducible [read-only dependency scan](sql/hosted-machine-dependency-audit.sql). This is neither a sound complete call graph nor a safe grant generator: strings/comments and overloads may overcount, dynamic/unqualified/quoted calls, parsed SQL bodies, triggers, RLS policies, operators, casts and other schemas may be missed. PostgreSQL does not track all body dependencies for string-defined functions. Review exact bodies and ownership privately, including transitive effective execution context and non-function dependencies; do not infer absence of hidden guards from text counts.

The bounded scan found 109 distinct candidate functions (102 SECURITY DEFINER), 230 candidate edges and four session_user text matches, despite zero matches among direct roots. All definer candidates in this bounded set had explicitly empty search_path. Their ownership is concentrated in one role with elevated RLS bypass or superuser capability; this is not least-privilege machine ownership. Two definer candidates have effective browser-role EXECUTE, requiring classification against ordinary RPC behavior, not automatic revocation. A separate private table catalog check confirms common elevated ownership. No exact live owner, role/ACL details, function definitions or vulnerability-specific metadata retained in public Git. An empty search_path is not proof of safe code, owner or unqualified relation resolution.

| Bounded purpose scope | Expected direct roots | Present | Reachable candidates | Definer candidates | session_user text matches |
| --- | ---: | ---: | ---: | ---: | ---: |
| Transfer | 29 | 28 | 92 | 85 | 3 |
| Cleanup | 14 | 13 | 28 | 26 | 1 |
| Combined distinct | 38 | 37 | 109 | 102 | 4 |

Five roots are conservatively shared (including absent proposed claims predicate); 11 existing reachable candidates overlap. The table is a discovery estimate, not a permission assignment. Do not grant all transitive functions to new roles. SQL search found zero EXECUTE text matches in the bounded set; this does not prove absence of dynamic SQL or other indirect paths.

## Canonical compatibility risk and solution

Disposable fixture SQL replaces four canonical functions: attachment_runtime_preflight, require_bound_storage_cleanup, require_released_output_runtime and require_staff_output_runtime. These changes conditionally allow reviewed HTTP machine context while retaining historical login paths. Source review confirms the released and staff guards depend on the shared runtime preflight; cleanup must retain independent purpose and destination binding. Do not copy these replacements into production as-is. Freeze and compare current definitions, signatures, owners, dependencies, security configuration, gate semantics and ordinary/historical callers against immutable reviewed source. Re-evaluate every indirect login/role guard and ensure a trusted live machine check occurs on every new path; maintain old login constraints and reject wrong-purpose caller contexts. No broad authenticator membership for historical roles, no claim-only fallback, no spoofable request-local marker standing in for authorization.

## Ownership decision (proposal, not applied)

Prefer separate non-login owners for new transfer and cleanup wrappers/private functions. A narrowly scoped shared identity guard may be owned separately, with only required registry/session/account read privileges and no storage mutation privileges. Auth hook owner and exact access rights require independent review; no common all-powerful owner, no blanket ownership transfer of existing canonical functions, no new elevated role. The fixture's common owner is not selected as production design. Canonical functions execute with their own definer privileges; limited wrapper ownership alone cannot eliminate downstream privilege escalation or cross-purpose confused-deputy risk.

```mermaid
flowchart TD
 U[Existing user API and Auth] --> O[Unchanged ordinary RPC boundary]
 T[Transfer machine role] --> TW[Transfer-only wrapper owner]
 C[Cleanup machine role] --> CW[Cleanup-only wrapper owner]
 TW --> G[Shared narrow identity guard]
 CW --> G
 TW --> A[Reviewed canonical transfer path]
 CW --> B[Reviewed canonical cleanup path]
 O --> D[Canonical domain authorization]
 A --> D
 B --> D
 D --> R[Private RLS data]
 G --> S[Private registry and session checks]
```

## Production-specific preconditions and implementation sequence

1. Privately freeze exact hosted schema/version/role snapshot and independently verified backup/rollback evidence; resolve Worker provenance discrepancy. Do not embed live identifiers or body dumps in public Git.
2. Complete body-level dependency closure, including trigger/RLS and relation/column accesses and all historical paths. Resolve overloads, owner changes, role inheritance/SET ROLE and effective nested execution context. Classify two observed browser-executable candidates, do not revoke ordinary helper grants blindly.
3. Produce reviewed per-signature privilege matrix: entry role, wrapper owner, exact guard, canonical callee and owner, allowed data columns, required row policies, explicit denials. No direct table grants to machine caller roles; no permission inheritance between purpose roles. Shared guard only minimal read and identity validation.
4. Design production-specific migration and rollback, preconditions comparing exact definitions/ACLs; preserve 37 ordinary signatures, browser privileges and behavior, legacy login guard semantics, deny-by-default machine registry and no active identities. Do not install disposable fixture SQL.
5. Build local regression cases for wrong role/purpose, ordinary user, historical role, stale session/registry, forged context, cross-tenant/destination, exact receipt, indirect guard checks and failed migration preconditions; test owner isolation and nested authorization. Verify actual signed Auth claims only in separately authorized hosted trial.
6. Keep H1/H5 partial and H2–H4 open/blocked. No credentials, hooks, schema changes, deployment or real provider execution until separate approvals and independent recovery gates. Preserve pending evidence on rollback; never free capacity on uncertain remote cessation.

Existing UI and filename privacy preserved, no manual change. Auth hook/backup/provider metadata unavailable; full dependency closure and exact production migration remain open. References: https://www.postgresql.org/docs/17/ddl-depend.html ; https://www.postgresql.org/docs/17/sql-createfunction.html ; https://www.postgresql.org/docs/17/perm-functions.html .

### 13D7E — disposable purpose-separated machine owner candidate — 2026-12-09
13D7D 879ea31b5f230db5d100e721103c45f529754177 passed Backend CI 48245655571, Workers 48245655526 and SQL 48245655578. Add guarded fixture-only overlay after all operation fixtures: retain original owner as transfer owner, move nine cleanup operations and exact canonical EXECUTE grants to cleanup-only owner, move machine validation to shared identity owner, move token hook to separate Auth issuance owner. Narrow identity reads and policies; transfer retains existing actor-binding reads and nested lifecycle guard access. No changes to canonical function owners or public wrapper signatures/ACLs; no new authenticator membership or hook registration. New catalog and role-denial regression precedes existing cleanup, multipart, staff, lifecycle, real-domain and ordinary-token-hook regressions in disposable CI. This reduces direct owner grant overlap, not a complete transitive privilege proof: canonical privileged owners, request-local context trust, exact hosted policy/ownership, signed issuance and remote recovery gates remain unresolved. Overlay is not production SQL. CI pending; next validate, then expand exact per-signature grant matrix and negative tests as needed. No live mutation, UI/manual change, credentials, or deployment.
