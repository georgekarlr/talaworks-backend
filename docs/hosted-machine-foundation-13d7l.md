# Disabled production machine identity foundation — 13D7L

2026-12-09. **INERT FOUNDATION REVIEW DRAFT / NOT EXECUTED OR ACCEPTED.** Operator prefers development first, routine tests deferred, existing Free-tier production target. Preserve existing email authentication, signing, ordinary Data API behavior, UI and filename privacy. No deployment or migration authorized. 13D7K preflight remains unexecuted. Supabase changelog markdown inaccessible; current API security and PostgreSQL role/default ACL documentation reviewed; no new Supabase feature invoked.

## Goals, decisions, before/after

Before: reviewed disposable machine ownership model and a read-only preflight draft. After: narrowly scoped, staged SQL foundation and explicit empty-foundation rollback review drafts. Do not remove fixture guards or promote the disposable domain fixtures to production. The proposed first installation intentionally excludes all 39 public machine wrappers, 45 private functions, 38 direct dependency grants, Auth-table policies and four canonical guard replacements. This reduces the first installation's scope; it is NOT a complete machine identity implementation.

[Forward foundation draft](sql/hosted-machine-inert-foundation-draft.sql) defines six restricted non-login roles, one new private schema and one empty RLS-protected registry with unique subject, exact purpose, disabled default. No policies, machine-access grants, authenticator membership or registry subjects. Existing canonical owners and grants unchanged. Administrator retains ownership of the empty namespace and registry. New roles still inherit implicit PUBLIC privileges elsewhere; this is not an assertion of complete role isolation. PostgreSQL 16+ may automatically grant an administrative membership to a non-superuser role creator; the candidate permits only the pinned installer as a direct member, and rejects candidate outbound memberships. Actual role creation rights and membership options require private review. No change to global default privileges. Inspect object creator defaults; explicit revocation on new objects plus direct ACL assertions reject additional grantees, not a full cluster privilege proof.

Both SQL artifacts have a deliberate unconditional review interlock and terminal ROLLBACK. They are review drafts under docs/sql, not executable production migrations. No command executed, no test or CI dispatched. To become a real migration, a separately reviewed artifact must pin target and installer, accepted catalog snapshot, exact expected object state, recovery evidence and authorization, replace the draft interlock with enforceable prerequisites, and explicitly decide transaction commit. Do not remove the interlock merely because local CI previously passed.

## Architecture

```mermaid
flowchart TD
 A[Existing ordinary Auth and public RPCs] --> B[Existing canonical database]
 P[Read-only preflight and private approval] --> I[Six restricted roles]
 I --> R[Empty private registry — default disabled]
 R -. later separately reviewed .-> G[Identity guards and restricted grants]
 G -. later separately reviewed .-> W[Machine wrappers and canonical paths]
 W -. separate hosted acceptance .-> T[Actual signed issuance and storage]
```

## Specific causes and solutions

- Existing fixtures assume a disposable database, known Auth shape and elevated installer; do not reuse their installation directly. Stage inert objects first and leave every canonical dependency and existing setting untouched.
- Default privileges may grant rights even without an explicit GRANT; reject unexpected direct ACLs on newly created objects, never alter global defaults just to install this candidate.
- Role attributes alone do not exclude role switching. Check proposed membership direction, actual installer privileges and role graph; future phases must separately review all memberships and grants.
- An empty registry after operation is not proof that it was never used. The [empty-foundation rollback draft](sql/hosted-machine-inert-foundation-rollback-draft.sql) is valid only for an independently verified never-activated foundation. Explicit lock and empty-state checks, exact owner/ACL review and RESTRICT drops; no cascade, DROP OWNED, blanket revocation, business-table changes or removal of pending evidence. Review any added objects/constraints and external dependencies privately before generating an executable rollback. No data recovery capability is supplied by this rollback.

## Step-by-step sequence

1. Resolve 13D7K preflight and exact Data API exposure; establish independently recoverable backup/restore evidence and deployed Worker provenance. No new project or subscription upgrade chosen.
2. Review the inert foundation draft privately, including current installer capabilities, event triggers, role creator memberships, object defaults, exact target and transaction lock budget. Create an approved, versioned migration only after prerequisites; do not apply this draft.
3. After separate disabled-installation approval, install only the inert objects and privately compare existing ordinary RPC/ACL baseline and newly created object/role state. No registration, credentials or storage calls.
4. Prepare separate guard-only candidate with narrow owner privileges and exact claims/session contract. Review Auth schema ownership and RLS; no hook registration. Do not enable ordinary or machine gates.
5. Prepare role-specific operation wrappers and canonical guard compatibility, preserving historical caller restrictions and ordinary user semantics. Complete transitive authorization review.
6. Obtain separate approval for signed identity verification and independently controlled execution acceptance. Actual remote storage remains disabled until witness/cessation/resource evidence and all applicable gates are met.

## Disposition

The next implementation candidate can prepare the private identity-guard layer; production execution remains blocked. L0 historical local pass, new drafts untested; H1/H5 partial, H2/H4 open, H3 blocked, H6 unauthorized and H7 not accepted. No live mutation, credentials, backup creation, deployment, manual tests, CI invocation, merge, UI or user manual change. References: https://supabase.com/docs/guides/api/securing-your-api ; https://www.postgresql.org/docs/17/sql-createrole.html ; https://www.postgresql.org/docs/17/sql-alterdefaultprivileges.html ; https://www.postgresql.org/docs/17/sql-droprole.html .

### 13D7M — private machine identity guard preparation — 2026-12-09
See [private guard review](hosted-machine-guard-13d7m.md). Staged review draft derives the three existing predicate/guard signatures, uses dedicated guard owner, four role-specific read policies and 14 column read grants, preserves the inert registry and leaves issuer deliberately unconfigured (deny). No machine caller or operation owner EXECUTE grants, Auth hook registration, canonical changes or active identities. Unconditional review interlock and terminal ROLLBACK; not a migration. Scope of read policies and actual hosted grants/DDL authority require review; no executable rollback yet. Draft untested and unexecuted; no CI or manual tests dispatched, live mutation or UI/manual change. All hosted blockers remain.
