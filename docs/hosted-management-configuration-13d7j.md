# Hosted management configuration evidence — 13D7J

2026-12-09. **PARTIAL HOSTED BASELINE VERIFIED / MIGRATION NOT ACCEPTED.** Review only. The 13D7I head 202881d9e89ed77d034caa74338cd4b3be10367b passed Backend CI 48249974091, Workers 48249974070 and SQL 48249974042.

## Goals and decisions

Preserve the existing Free-tier production target, ordinary email-based authentication, and application design. The operator prefers direct production development rather than a separately provisioned staging project; this is not permission to apply an unreviewed migration or to bypass independent recovery requirements. Use disposable local regression environments for rehearsal. No subscription upgrade selected. No new Auth hook, role, credential, provider or feature-gate change.

## Operator-provided evidence

The operator supplied dashboard screenshots of the configured production project (Auth hooks, sessions, signing key type, Data API summary), and confirmed no available database backups. The first hook screenshot was for another project and was excluded; the subsequent screenshots identify the configured target. Raw screenshots, identifiers, key IDs and detailed account metadata are not retained in public Git.

- Auth hook baseline: no existing hooks shown. Ordinary email authentication remains separate from proposed machine token issuance. Preserve ordinary claims and refresh behavior; do not register candidate hook yet.
- Session baseline: current ordinary access-token lifetime and refresh settings observed. Candidate machine lifetime remains independently limited to 300 seconds; preserve ordinary expiry, no global session-policy change. Free-tier advanced session controls are unavailable in the shown dashboard.
- Signing baseline: current asymmetric P-256 key, previously used shared-secret key still listed. Reviewed client uses JWKS verification with ES256 or RS256 only, required subject/session/issued/expiry claims and bounded lifetime. ES256 is a compatible algorithm; actual hosted machine issuance and signing verification remain untested. Do not rotate/revoke keys or retrieve secret material.
- Recovery: operator confirms no database backups; no independently verified restore capability established. Record as hard recovery limitation, not acceptance of irreversible data loss. Reversible schema rollback is not data recovery. Independent backup/restore evidence must be established before production migration. A direct production preference does not resolve H2/H3/H6.
- Data API: dashboard summary indicates no exposed tables, two exposed schemas, two exposed functions, automatic exposure of new tables enabled. Selected schema/function names not shown; do not assume which ones are selected. Preserve existing settings during review. Review disabling automatic exposure of new tables and impact on default grants before any separately approved change.

## Read-only catalog reconciliation

Queries restricted to the configured database catalog and selected namespaces (public, tw_identity, graphql_public). No application rows, RPC calls, signing material, or business data accessed. Exact previously reviewed ordinary public RPC surface remains present in the public namespace by count; browser EXECUTE privileges also present. Across the inspected namespaces, the number of effective browser execution grants differs from the dashboard exposure summary. Unrestricted PUBLIC EXECUTE counts also differ from role-specific execution counts. The dashboard may count a different privilege dimension; numerical coincidence does not identify actual exposed endpoints. Schema USAGE privileges are not the PostgREST exposed-schema allowlist.

No matching pgrst.db_schemas or pgrst.db_extra_search_path entries returned in the inspected database/role settings for authenticator and database defaults. This does not prove settings absent at the management plane or runtime. Exact exposure remains unresolved. Obtain expanded dashboard schema/function lists and reconcile against reviewed signatures and effective privileges. No authenticated or anonymous live RPC probes performed. No grant or setting changed.

## Production readiness sequence

Before: operator evidence pending. After: Auth hook/session/signing baselines recorded, backup absence acknowledged, Data API summary partially reconciled through catalog checks. Still require selected schema/function names, verified independent recovery, serving provenance, exact canonical dependency/ownership review, provider cessation, independent witness and separately approved acceptance trial.

1. Complete read-only Data API selection inventory. Identify ordinary public RPC expectations without expanding grants or making private schemas exposed.
2. Review default-exposure change impact separately; preserve existing ordinary API behavior, exact signatures and effective grants.
3. Establish recoverable private backup and tested isolated restore before production changes; no customer-data exports into Git or chat. If no recovery option is established, stop at review.
4. Resolve exact deployed Worker/source parity and B2 boundary, witness independence and terminal execution. Unknown effects remain quarantined.
5. Only then prepare reviewed production-specific reversible migration and rollback with immutable preconditions and separate authorization. Keep machine registry disabled and ordinary user settings unchanged. Actual signed issuance and live storage activation remain separately gated.

```mermaid
flowchart TD
 A[Existing production project] --> B[Read-only management baseline]
 B --> C[Data API exact exposure review]
 C --> D[Verified recovery and provenance]
 D --> E[Production migration review]
 E --> F[Separately approved disabled installation]
 F --> G[Separately approved isolated acceptance]
```

L0 local pass; H1/H5 partial, H2/H4 open, H3 blocked, H6 not authorized, H7 not accepted. Existing UI and filename privacy preserved; no user manual change. No production migration, deployment, backup creation, credential issuance or subscription change.

### 13D7K — production migration preflight preparation — 2026-12-09
See [preflight preparation](hosted-machine-preflight-13d7k.md) and [SELECT-only review query](sql/hosted-machine-migration-preflight.sql). Consolidates ordinary RPC contracts, existing dependencies and guard signatures, expected columns, candidate object collision checks, direct private relation privileges, bounded function snapshot digest and default ACL inventory. Mandatory manual evidence remains explicit and migration_ready is always false. New query unexecuted/untested; operator deferred routine CI and manual testing. No new hosted observation or gate acceptance; Data API selections, recovery, provenance, witness and cessation remain unresolved. No live mutation, UI/manual change or deployment.
