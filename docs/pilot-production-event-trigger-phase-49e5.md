# Phase 49E.5 — production event-trigger permission correction verified

## Evidence (December 15, 2026)
Reviewed commit 9e0e062c7233f61047fc5f1088603d09fb3183c2: [Backend CI](https://github.com/georgekarlr/talaworks-backend/actions/runs/49577902036) and [Workers compatibility](https://github.com/georgekarlr/talaworks-backend/actions/runs/49577902182) passed. Fresh hosted baseline: 76 recorded migrations, revised exact unordered ACL predicate true, five reviewed grant entries, original helper fingerprint and non-ACL metadata, original enabled trigger, one gate row with 23 closed gates, 50 private RLS tables and zero direct browser table/column boundary violations.

Under the user's authorization for the narrow event-trigger correction, submitted the exact committed candidate once. Supabase reported success. Migration history confirms **20261215153707 talaworks_49e5_guarded_event_trigger_acl**, bringing the count to 77. No other DDL or settings changes.

## Independent postflight
| Check | Observed |
|---|---|
| Helper definition fingerprint | Unchanged |
| Full non-ACL function metadata digest | Identical to preflight |
| EXECUTE entries | Exactly postgres and service_role, original grantor, no grant option |
| Effective anon/authenticated EXECUTE | Both false |
| Effective service_role EXECUTE | True |
| Event trigger | Same identity, binding, owner, enabled state and three DDL tags |
| Feature gates | Single row, same 23 names, all false |
| Private RLS tables | 50; no direct browser table/column boundary violations |
| Ordinary public browser-executable SECURITY DEFINER functions | Zero |
| Security advisor | 34 informational RLS/no-policy findings, one leaked-password warning |

Both previous event-trigger EXECUTE warnings are absent from the refreshed advisor. No new warning category appeared. This is evidence of the applied ACL correction, not an assertion that all security or operational acceptance requirements are complete.

## Cause and resolution
The initial candidate was rejected before revocation because the hosted collation sorted the catalog-derived and expected arrays differently. The revised exact unordered-set and cardinality predicate passed both CI and hosted preflight. It preserved the original strict grant metadata validation. The revised transaction succeeded and independently verified the intended result.

| Before | After |
|---|---|
| 76 recorded migrations | 77 |
| Five helper ACL entries | Two |
| Three advisor warnings | One |
| Existing helper body and trigger | Unchanged |
| Closed feature gates | Unchanged |
| Free subscription and Auth settings | Unchanged |

```mermaid
flowchart LR
 A[Verified exact ACL baseline] --> B[Guarded revoke]
 B --> C[Unchanged trigger and function metadata]
 C --> D[Independent ACL and RLS boundary verification]
 D --> E[Advisor refresh: two warnings cleared]
 E --> F[Separate pilot preparation]
```

## Next steps and limitations
1. Record this verified production correction (this documentation-only commit).
2. Review the 34 informational findings by access path and intended deny-by-default design without adding broad policies just to suppress lints. Maintain the remaining Auth warning as an explicit Free-plan limitation; no subscription upgrade or Auth setting change.
3. Prepare a bounded hosted two-account acceptance matrix, exact frontend/backend review commits, test identity lifecycle and evidence/cleanup plan. Confirm recovery and maintenance arrangements before any hosted data mutation. Obtain specific approval for test accounts, hosted business journeys, provider/payment operations or feature gate transitions independently.
4. Keep production gates closed until separate readiness and activation authorization.

Automatic RLS after ACL removal was exercised in the disposable environment, not by creating hosted tables. No production business data or test accounts were created, provider operation initiated, deployment performed, or feature activated. Recovery capability and full hosted acceptance remain unverified. Existing app architecture, UI, filename policy and manual unchanged. No project identifiers or credentials recorded.