# Hosted RPC authorization and database boundary — 13D7B

Status: **BOUNDED CATALOG CHECKS PASS / HOSTED ACTIVATION NOT ACCEPTED.** 2026-12-09. Review only. No live mutation.

13D7A 125630e5bb043fa1b051f39280962dbb24ef409f passed Backend CI 48241397256, Workers 48241397235 and SQL 48241397245. Continue against exact configured database target identified in 13D7A. Live identifiers and detailed advisory metadata remain outside public Git.

## Goals, decisions and before/after

Before: 37 ordinary RPC names confirmed; signature/privilege parity unknown. After: source-derived expected identity argument names/types and return types compared to catalog metadata, effective browser EXECUTE compared to reviewed allowlist/grants, wrapper invoker/empty search_path verified, and private relation/column grants and machine prerequisites inspected. Keep existing schema and grants unchanged.

| Scope | Bounded result |
| --- | --- |
| Reviewed public RPCs | 37/37 exact identity arguments and non-set return signatures; 37/37 expected anon/authenticated EXECUTE |
| Wrapper security | 37/37 invoker; 37/37 explicitly empty search_path; 0 PUBLIC EXECUTE |
| Selected private schema | All inspected tables RLS enabled; no inspected browser relation or column grants |
| HTTP machine boundary | Candidate roles, registry schema and public machine RPCs not established |
| Security advisors | Findings remain for operator review |
| Hosted backup/PITR and Auth hook/signing | Not verified via available read-only tools |

Signature comparison excludes default argument semantics and body equivalence. Effective role privileges checked using PostgreSQL privilege predicates; PUBLIC EXECUTE checked separately with explicit/default ACL. RLS enabled is not proof of correct policies. Invoker wrappers may call privileged helpers. No business rows, credentials, token contents or Auth user records read; no RPC or machine sign-in invoked.

Reproducible source-derived SELECT-only checks: [hosted RPC catalog audit](sql/hosted-rpc-catalog-audit.sql). Expected list is reviewed ordinary surface, not all exposed functions; re-derive whenever contracts change. No proof of Data API exposure, canonical behavior, tenant isolation or alternate-path denial.

## Causes and solutions

- Historical restricted roles differ from proposed machine roles. Do not grant authenticator membership to historical roles to bypass login guards. Review exact role/function dependencies, owner privileges, hook preservation and rollback before any production-specific migration.
- Classify security advisor findings against intentional private helpers and actual exposure privately. Do not blindly revoke grants or change security mode, password settings or RLS.
- Backup/PITR and Auth configuration require management-plane evidence, not guesses from health or docs. Available connector does not expose these inventories. No backup or restore attempted.
- Deployment provenance mismatch and settings/version discrepancy remain open; do not redeploy merely to reconcile metadata.
- B2 terminal execution and independent administrative witness protection remain separate hard blockers.

## Architecture and next sequence

```mermaid
flowchart TD
 UI[Existing Pages UI] --> W[Canonical API Worker]
 W --> P[Reviewed public RPC wrappers]
 P --> G[Private authorization and domain guards]
 G --> D[Private RLS tables]
 W -. future approved machine identity .-> M[Narrow transfer and cleanup RPCs]
 M -. future .-> B[Private B2]
 M -. future .-> A[Independent witness and execution boundary]
```

1. Preserve reviewed artifact and source/configuration provenance; reconcile effective hosted version.
2. Review advisory evidence privately; inspect authorized Auth hook, signing profile, session policy and backup metadata without secrets.
3. Establish exact machine RPC/private dependency matrix; design production-specific migration and rollback (not disposable fixture SQL). Review role owner, privileges and ordinary Auth parity.
4. Obtain sanitized B2 account/bucket/key capability and recovery semantics evidence from operator; independent witness decision pending.
5. Only after separate approval, test bounded synthetic machine issuance, role denial, canonical behavior/receipts and resource acceptance. Keep real file activation off.

References: https://supabase.com/docs/guides/database/functions ; https://supabase.com/docs/guides/api/securing-your-api ; https://supabase.com/docs/guides/platform/backups ; https://supabase.com/docs/guides/observability/advisors . Changelog markdown unavailable; no Supabase implementation change.

H1/H5 partial catalog evidence only, H2–H4 open/blocked, H6 not authorized, H7 not accepted. Existing UI and filename privacy preserved; no user manual change.

### 13D7C — advisory classification and machine identity preparation — 2026-12-09
13D7B 086b44f3be3e48f82121d890abffeff4f22319ea passed Backend CI 48243804006, Workers 48243803956 and SQL 48243803986. See [hosted advisory classification and machine identity preparation](hosted-machine-migration-review-13d7c.md). Read-only evidence distinguishes private RLS/no-policy findings, one event-trigger helper underlying two warnings, and Auth password protection warning. Source-derived 39 machine signatures (29 transfer, 10 cleanup), 38 direct dependencies, 37 present; candidate predicate absent. Direct dependency SECURITY DEFINER and transitive authorization/ownership need review. Staged migration/rollback requirements only; no live mutation, no migration execution, no advisory remediation or UI/manual change. H1/H5 partial, H2–H7 not accepted.
