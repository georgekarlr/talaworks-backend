# Phase 49D.11 correction — exact committed-removal replay

## Evidence and goal
Backend `cadbb7386291f81d418e37677afa1773606d31a5`, [CI 49550993039](https://github.com/georgekarlr/talaworks-backend/actions/runs/49550993039): Node matrices, billing SQL and Workers compatibility passed; core disposable PostgreSQL job failed at removal regression line 183. The actual 13D20F routine `record_committed_draft_removal_v3` completed the first matching observation but failed on the acknowledged replay with ambiguous column `r.id`. Table aliases `a` and `r` collide with declared PL/pgSQL row variables. This is evidence from the disposable cluster, not a verified hosted incident.

## Decisions and before/after
Keep the historical source unchanged. Extract a review-only candidate changing just the two replay-query aliases to distinct names. Preserve exact role, dispatch, digest, lock, timestamp, receipt, charge and error checks; no variable-conflict override, reduced authorization, new grants or change to unknown outcome handling. Add negative post-observation replay assertions for altered digest and dispatch. Existing UI and manual remain unchanged; no filename exposure.

```mermaid
flowchart LR
 R[Administrative observation replay] --> V[Existing dispatch and digest checks]
 V --> C[Unambiguous stored attempt and reservation join]
 C --> I[Exact committed acknowledgement]
 V --> D[Conflicting replay denied]
 C --> X[Inconsistent receipt denied]
```

## Implementation and acceptance
1. Keep original 13D20F definition intact; extract the correction candidate into the existing disposable removal suite.
2. Reuse first observation, unknown retention, exact acknowledged replay and independent meter/receipt assertions. Verify altered digest and dispatch fail with their existing SQLSTATEs.
3. Require fresh CI for the exact correction commit. If green, continue actual recovery observation and staff-output publication in the disposable suite. Independently review current hosted definition, ACL/ownership, gates, rollback and migration preflight before any separately authorized hosted correction.

## Limits
Source change only; CI has not yet been observed for this commit. The candidate is an extraction source, not a deployable migration. No hosted database, provider calls, credentials, payments, deployments or activation. Physical absence and writer assurance remain unverified.