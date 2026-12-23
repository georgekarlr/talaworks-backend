# Phase 49D.19 — migration authorization checkpoint (review only)

## Verified evidence (December 15, 2026)
Exact code baseline fb66758391e4bcba93e024a3b2855e5da9d46fb6: [Backend CI](https://github.com/georgekarlr/talaworks-backend/actions/runs/49562044174) all four jobs passed; [Workers compatibility](https://github.com/georgekarlr/talaworks-backend/actions/runs/49562044157) passed. The tightened preflight query, rendered from the reviewed query template and source-derived bodies using SQL MD5, was run as a read-only SELECT against the designated production project identified from the private frontend plan. Result: original_baseline_ready_for_review=true, migration_authorized=false; five original function definitions and exact execution boundaries, four original validated CHECKs, exact 23-gate inventory with all false, one singleton row. Migration history 74 entries, latest 20261210165418 talaworks_13d21c_closed_payment_recovery_ingress. Aggregate counts of canonical storage attempts, dispatches, legacy multipart sessions, removal jobs, incomplete recovery jobs, enforced quota rows and applicant attachment reservations are each zero. These are point-in-time observations, not a lock or proof of provider state. No customer records, provider identifiers or project reference in this document.

## Goal, cause and decisions
The historical identifier regular-expression repetition bound is not compatible with the PostgreSQL regex engine at the reviewed 512-character policy; the historical removal replay uses aliases ambiguous with PL/pgSQL row variables. Existing reviewed corrections preserve the identifier policy and replay semantics. Separate schema-only transactions make attribution and failure handling clearer. Choose the narrower alias correction first, followed by the identifier correction. No production work until explicit scope authorization and fresh checks. The user's prior preference against a mandatory separate backup product remains unchanged; verified recovery capability is not established, and the owner must decide the recovery/maintenance plan before executing production DDL.

| Before | After authorized and verified transactions |
|---|---|
| Historical removal function | Alias-only replacement, identical non-body metadata |
| Four identifier functions and four CHECKs with historical syntax | Reviewed length/ASCII predicates, same 1–512 policy |
| 74 history entries | Two separately recorded migration entries, if both succeed |
| Closed gates and restricted grants | Same closed gates and grants |
| UI and manual | Unchanged |

```mermaid
flowchart LR
 P[Exact CI and refreshed baseline] --> A[Explicit scope authorization]
 A --> R[Removal correction]
 R --> V[Read-only intermediate verification]
 V --> I[Identifier correction]
 I --> F[Read-only final verification]
 F --> G[Separate pilot acceptance; gates stay closed]
```

## Explicit authorization scope
Authorize only the two guarded schema transactions emitted by the reviewed generators at the exact code baseline above, against the designated production database. This does not authorize storage deletion, customer-data changes, grant changes, gate activation, deployment, Auth settings changes, actual hosted test accounts, billing or provider operations. No automatic retries or rollback migrations. The following is a runbook, not a claim of execution.

## Sequence and stop conditions
1. Confirm owner authorization, appropriate maintenance window and recovery plan; identify exact target again. Refresh history, original function bodies, constraint definitions, complete grants, gates, private RLS boundary and unresolved/ledger counts. Stop on any drift or ambiguous access. Recheck exact committed generators; no substitutions.
2. Generate removal SQL using `python3 scripts/generate-removal-replay-correction.py` from the verified code baseline. Inspect emitted transaction, ensure guarded original function body, owner-only ACL, closed gates and unresolved removal denial; use the migration history-recording mechanism with one transaction boundary, after verifying runner semantics. No fixture flags. Apply only once if authorized. On any error or uncertain response, stop and inspect catalog/history rather than retry.
3. Intermediate read-only postflight: history has one additional expected migration; removal body exactly corrected and same OID/owner/security/search path/ACL; all four identifier function and CHECK baselines remain original; all gates closed; no new unresolved operations. Do not require the original-only combined readiness boolean to remain true after the first correction. Stop if inconsistent.
4. Generate identifier SQL using `python3 scripts/generate-identifier-correction.py`; inspect exact eight original guards and four function/four CHECK replacements. Revalidate original identifier baseline, gate inventory and ACLs independently, and ensure no in-flight work or external provider operations. Apply one guarded transaction only if authorized; lock and statement timeouts apply. Positive full guarded identifier migration path has not been executed yet. Stop on any error.
5. Final read-only postflight: history has two expected new entries; five corrected function bodies exactly match source, metadata and grants preserved; four constraints validated and exact intended expressions; original gate inventory unchanged with all false, no new unresolved operations; compare private RLS and table/column grants. Refresh security advisors. No application business function invocation in hosted postflight. A failed transaction should roll back; ambiguous response requires catalog/history reconciliation. Never automatically reinstall old incompatible regex definitions on a database with new state.
6. Remaining separate work: review the event-trigger EXECUTE advisor and leaked-password protection, actual two-account hosted authorization and provider/payment acceptance, then separately authorize any gate activation or deployment.

## UI, manual and limitations
No application code, user-visible workflow, filename display, design or manual changes. This documentation-only checkpoint records successful current preflight; neither migration was applied. Recovery capability and positive full identifier migration execution remain unverified. All hosted acceptance and deployment gates remain closed.