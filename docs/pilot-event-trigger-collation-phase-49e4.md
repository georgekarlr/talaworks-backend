# Phase 49E.4 — event-trigger ACL collation correction (review only)

## Production evidence (December 15, 2026)
At 1c8b276e8ddca4a28a8c28490f6dba59d91d9182, [Backend CI](https://github.com/georgekarlr/talaworks-backend/actions/runs/49573214956) and [Workers compatibility](https://github.com/georgekarlr/talaworks-backend/actions/runs/49573214688) passed. User authorized the narrow reviewed production revoke, with all gates closed and Free subscription unchanged. Fresh hosted inspection confirmed history=76, five expected EXECUTE entries with correct grantor and no grant options, unchanged helper fingerprint, enabled trigger, 23 false gates, 50 private RLS tables and zero direct browser table/column violations. Submitted exact reviewed candidate once. Supabase rejected with SQLSTATE 40001, Event helper ACL mismatch, before REVOKE. Read-only postflight: history still 76, five grants and effective anon/auth/service execution unchanged, non-ACL function metadata unchanged, same trigger, 23 gates closed. No retry.

## Specific cause
The original guard sorted ACL names derived from the catalog and an expected text array. Production reported en_US.UTF-8 collation. A read-only diagnostic returned actual [PUBLIC, anon, authenticated, postgres, service_role] and expected [anon, authenticated, postgres, PUBLIC, service_role], array equality false despite the same five entries. Count=5 and all effective execution checks true. The disposable test environment did not expose this ordering discrepancy.

## Decisions and solution
Keep exact ACL membership and original guard/postconditions, but remove ordering dependency. Bidirectional array containment, equal cardinality, and the independent count of all ACL entries require exactly the reviewed set; IS NOT TRUE rejects NULL. Grantor, EXECUTE privilege and no grant-option filter unchanged. Deliberately permute expected list so the regression does not rely on matching enumeration order. Add positive and missing/extra/duplicate/NULL inventory cases to the rollback-only fixture. Existing non-superuser revoke and three automatic RLS DDL tests remain. No other production SQL changes.

| Before | After |
|---|---|
| Locale-dependent ordered-array equality | Exact unordered ACL membership and cardinality |
| False rejection on hosted collation | Matching sets accepted regardless of order |
| All existing security checks | Preserved |
| Production history | 76, unchanged |

```mermaid
flowchart LR
 A[Read existing ACL] --> B[Filter exact grant metadata]
 B --> C[Set equality and exact cardinality]
 C --> D[Guarded revoke]
 D --> E[Verify unchanged trigger, metadata and gates]
```

## Steps
1. Record rejected transaction and confirmed unchanged hosted baseline (done).
2. Modify only candidate ACL comparison and add permutation/negative regression cases (this commit). CI pending.
3. Verify exact-commit CI, then refresh hosted source-derived baseline and diagnostic for revised comparison. Stop on drift. No automatic retry.
4. Review and submit the corrected narrow revoke under explicit authorization; verify expected history=77, effective browser denial, owner and service-role grants retained, unchanged trigger and non-ACL metadata, all gates closed and private boundaries intact. Refresh advisors.
5. Keep Free subscription and Auth settings unchanged. Hosted acceptance and recovery capability remain unverified.

No production permissions, customer records, gates, UI, filename display, manual, deployment or subscription changed. The revised candidate is not yet executed or verified by CI. No claim of resolved advisor warnings.