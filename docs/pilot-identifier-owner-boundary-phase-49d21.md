# Phase 49D.21 — identifier transaction rollback and restricted owner correction

## Production evidence, December 15, 2026
At e526dacc75b937b2037dcba9fcadec548db1037e, [Backend CI](https://github.com/georgekarlr/talaworks-backend/actions/runs/49563317354) and [Workers compatibility](https://github.com/georgekarlr/talaworks-backend/actions/runs/49563317420) passed. Refreshed production preflight: history 75, removal body corrected, all four identifier function/constraint baselines original, all five exact ACL boundaries, one singleton and exact 23 closed gates, zero affected ledger counts and zero private table/column boundary violations.

The user-authorized identifier migration was submitted once using the revised exact generator DO block and migration runner transaction envelope. Supabase rejected it with SQLSTATE 42501, "must be owner of function recovery_observe_v2". Post-failure read-only catalog and history confirmed 75 entries, no new migration record, all four original function fingerprints and validated CHECK definitions unchanged, removal correction preserved, 23 gates closed. No retry submitted.

## Specific cause and decision
Production postgres is not a superuser. The recovery observation function belongs to tw_attachment_http_cleanup_owner (NOLOGIN, NOINHERIT, NOBYPASSRLS); postgres has a sole platform-granted ADMIN-only membership with INHERIT and SET false. The owner has schema USAGE but no CREATE; postgres owns the schema. Earlier disposable tests did not exercise this positive ownership path. Do not transfer ownership or leave broader permissions. The historical 13D10K migration used a separate administrator-granted temporary non-inheriting SET membership and temporary schema CREATE, then revoked both while preserving the platform membership.

| Before | Revised review candidate |
|---|---|
| All four replacements attempted as postgres | One recovery replacement runs as existing restricted owner |
| No explicit positive owner test | Isolated nonsuperuser ADMIN-only membership rehearsal |
| Owner cannot CREATE in schema | Temporary CREATE only in guarded transaction |
| Original function and role boundaries | Exact non-body pg_proc, membership and schema ACL preservation |

```mermaid
flowchart LR
 A[Original fingerprints and ACLs] --> B[Locked migration]
 B --> C[Temporary SET-only membership and CREATE]
 C --> D[Replace one function as current owner]
 D --> E[Restore exact membership and schema ACL]
 E --> F[Other replacements and final metadata checks]
 F --> G[Commit only on success]
```

## Implementation and verification
1. Preserve original 49D.8 fingerprint predicates and four reviewed bodies/CHECKs. Generate restricted owner handoff for recovery_observe_v2 only. Require exact admin-only role baseline, nonsuperuser administrator and existing schema owner. Capture complete role membership and schema catalog row, grant only temporary non-inherited SET and CREATE, switch to owner, replace, reset, revoke and compare exact baseline. Existing transaction-wide function metadata, constraints and gate checks remain. Any failure aborts transaction. No permanent grant or owner change.
2. Add rollback-only fixture with a nonsuperuser administrative role and the real restricted recovery owner/function. Exercise direct replacement denial, generated handoff, metadata equality and exact privilege restoration. Uses fixture grantor rather than platform grantor; no fake original hosted fingerprints. CI pending. PG16 disposable role semantics are not proof of PG17 hosted success.
3. Stop until new CI passes and revised candidate is reviewed. Refresh live history, original identifier fingerprints, corrected removal, exact membership/schema and function ACLs, gate and ledger counts. Require specific authorization of temporary role handoff before reattempting. No automatic retry, rollback migration or activation.
4. If authorized and successful, verify history 76, five corrected definitions, four exact validated CHECKs, unchanged ownership/metadata/ACLs, closed gates, ledger and private boundary; refresh advisors.

## UI and limitations
No user-visible logic, UI, filename or manual change. Failed second transaction rolled back; no further production DDL. Recovery capability and full positive identifier migration remain unverified. The revised role handoff has not yet executed in CI or production. Separate authorization for any unrelated security settings, hosted business journey or deployment remains required.