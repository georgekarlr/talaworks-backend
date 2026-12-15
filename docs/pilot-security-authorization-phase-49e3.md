# Phase 49E.3 — security hardening authorization checkpoint

## Verified evidence (December 15, 2026)
Review head b19020da39b32df783cc0fe7adf558deaf51020e: [Backend CI](https://github.com/georgekarlr/talaworks-backend/actions/runs/49572711367) all four jobs passed; [Workers compatibility](https://github.com/georgekarlr/talaworks-backend/actions/runs/49572711369) passed. The repaired event-trigger fixture runs the exact reviewed revoke as a nonsuperuser and verifies automatic RLS for CREATE TABLE, CREATE TABLE AS and SELECT INTO in the modeled owner-rights context.

Refreshed hosted catalog, history and advisors through read-only access: 76 migrations, one singleton gate row with all 23 gates closed; postgres session/current role; observed function fingerprint 846ec2fbff751d24b890656d63c3a9bf unchanged, one enabled ensure_rls event trigger, same three DDL tags, postgres owner, pinned pg_catalog search path, SECURITY DEFINER event_trigger return type, no extension membership. Existing five EXECUTE entries unchanged (PUBLIC, anon, authenticated, postgres, service_role; postgres grantor, no grant options). Advisor results remain 34 informational no-policy findings, two warning entries for this helper, and one leaked-password protection warning. Target project reported ACTIVE_HEALTHY; designated organization's subscription plan is Free. No account or project identifiers in this public record.

## Goal and decisions
Only remove unnecessary PUBLIC, anon and authenticated EXECUTE grants on the observed event helper; retain the owner and service_role grants and the automatic RLS trigger. The helper is an event-trigger function, not an ordinary business RPC. Do not alter its body, ownership, search path, trigger, other functions, RLS policies or gates. Retain the Free subscription; leaked-password protection is a Pro-or-higher feature according to [password security documentation](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection). No automatic subscription upgrade or authentication settings change. Record the warning as outstanding with its entitlement constraint, not as resolved. No weaker custom password screening substitute or compromised credentials handled.

| Before | After authorized correction |
|---|---|
| 76 recorded migrations | 77 if migration succeeds |
| Five reviewed helper EXECUTE grants | Two: owner and service_role |
| Automatic RLS trigger | Preserved |
| 23 closed gates | Preserved |
| Free plan and leaked-password warning | Unchanged |

```mermaid
flowchart LR
 A[Green CI and fresh catalog] --> B[Explicit authorization]
 B --> C[Guarded revoke only]
 C --> D[Independent ACL and trigger postflight]
 D --> E[Refresh advisors]
 E --> F[Separate hosted pilot acceptance]
```

## Execution sequence (not executed)
1. Obtain specific authorization for the reviewed revoke in docs/sql/review-event-trigger-acl-phase-49e1.sql at the verified commit above. Confirm maintenance arrangements and refresh exact target, history, trigger/function metadata, five grants and closed gates. Stop on drift.
2. Submit only that reviewed candidate once through the migration history-recording transaction runner. Keep its lock/statement timeouts and guard/postconditions. Stop on error or ambiguous response; inspect before any retry.
3. Independent postflight: expected history 77, exact unchanged helper definition and non-ACL metadata, exact same trigger binding, owner and service_role grants only, no effective anon/authenticated EXECUTE, same closed gates and private table/column RLS boundary. Refresh security advisors; do not promise lint clearance before reading results.
4. Do not create test tables on production merely to verify trigger behavior. Separately review actual hosted acceptance with designated test accounts and recovery arrangements. Leave provider, billing and application activation closed.
5. Review future Auth entitlement and signup/reset UX separately. Do not upgrade plan or enable protection without owner decision. The existing 34 informational RLS/no-policy findings should be reviewed in context, not silenced by adding broad policies.

## UI and limitations
Documentation-only checkpoint. No code change, new UI, filename display or user-visible behavior; manual unchanged. No production mutations, Auth settings changes, deployment or activation. Automatic RLS regression was disposable and modeled creator ownership rights, not a hosted DDL test. Recovery capability and full live tenant/provider acceptance remain unverified.