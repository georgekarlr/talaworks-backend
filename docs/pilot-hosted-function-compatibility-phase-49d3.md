# Phase 49D.3 — reconcile later hosted function bodies

## Baseline and objective
Backend d2999afae8a56c5dd6e284de8e9bbf65915882d8: CI 49536018001 succeeded on both Node versions (626 each), billing SQL and 12-input actual PostgreSQL core pilot authorization sequence; Worker runtime run 49536017922 succeeded. Frontend 7ae2631609a298df7356e5a16c00aa47a2747398 CI 49535559221 passed 197 Node tests, complete workspace browser and retention. No backup product.

## Cause, scope and decisions
Initial pilot SQL regression runs C2/C3/D1 candidates, not all 74 hosted migrations. In read-only hosted catalog inspection on December 15, 2026, compared actual pg_proc.prosrc (trimmed outer whitespace only) with 10 selected function bodies from reviewed 13D11A, 13D20G, 13D20H source: actor, bootstrap, paid_database_term_matches_v2, data_only_quota_essential_v2, paid_managed_bytes_v3, file_quota_completion_v3, require_paid_file_allocation_v3, account_database_quota_v1, guard_data_only_quota_activation_v2, enable_paid_file_quota_v3. Each had exactly one definition and matching body (10/10). No business function invocation. This is not an entire schema fingerprint or a new deployment.

Before: candidate actor lacked later deleted-account and machine-subject checks; later paid quota code not exercised in core CI. After: extract five exact definitions from source at runtime (no hand-copied replacement implementations), install only in the fresh isolated core fixture with minimal registry and billing dependencies; exercise ordinary valid session, deleted/banned/expired/registered-machine/anonymous/foreign-session denial, no bootstrap for denied actors, paid predicate scope/receipt/checkout/amount/currency/allowance/expiry, bounded case completion and revocation/pause classification. No actual payment, enrollment, provider, credential or hosted change. Full quota triggers and file allocation/enrollment functions are body-matched, not executed in this subset.

## Architecture
```mermaid
flowchart LR
 M[Reviewed migration sources] --> X[Exact definition extractor]
 X --> C[Read-only hosted body comparison]
 X --> F[Disposable subset fixture]
 F --> S[Real session and paid predicate assertions]
 S --> R[Rollback]
```

## Implementation
1. Add source extractor with fixture and read-only catalog modes; no network. Run catalog mode only against authorized project.
2. Append selected later-function regression to --pilot mode after original 12 inputs; do not change full SQL sequence.
3. Use minimal synthetic dependency tables and rollback; retain private ACLs. Add no UI, new design or manual changes.
4. Run existing independent backend CI and inspect both old and new assertions; next verify actual metering triggers and full migration dependencies with exact reviewed schema.

## Limitations
CI pending. The fixture deliberately supplies only referenced columns; does not establish real billing constraints, settlement, paid activation, quota trigger/lock behavior, real Auth, machine-context authentication or full hosted schema replay. No production deployment or activation. No provider or customer data read or written. 
