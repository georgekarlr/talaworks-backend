# Phase 49E.1 — event-trigger security hardening (review only)

## Evidence (December 15, 2026)
Both prior production corrections verified; 76 migration entries, exact 23 gates closed. [Backend CI](https://github.com/georgekarlr/talaworks-backend/actions/runs/49571525782) and [Workers compatibility](https://github.com/georgekarlr/talaworks-backend/actions/runs/49571525788) passed at 8249585d611a1ac0ed469b3596335701a9f651cb. Fresh advisor: 34 informational private RLS/no-policy findings, two warning entries for public.rls_auto_enable(), one leaked-password warning. Zero ordinary public browser-executable SECURITY DEFINER functions. Catalog confirms one postgres-owned event-trigger helper, pinned pg_catalog search path, observed definition fingerprint, one enabled ensure_rls ddl_command_end trigger for CREATE TABLE, CREATE TABLE AS and SELECT INTO, and no extension membership. ACL has PUBLIC, anon, authenticated, postgres and service_role, all EXECUTE without grant option. No live mutation.

## Goal, decisions, before/after
Remove public and browser EXECUTE only; preserve owner, service_role, exact function body/metadata, automatic RLS trigger and closed gates. This is privilege hygiene, not evidence of a callable business endpoint or actual exploit. Keep 34 informational findings pending scoped review; do not introduce policies solely to silence lints.

| Before | After authorized correction |
|---|---|
| Five existing helper EXECUTE entries | Owner and service_role only |
| Automatic RLS | Preserved |
| Function body, trigger, owner | Unchanged |
| Feature gates | Closed |

```mermaid
flowchart LR
 A[Catalog and exact ACL baseline] --> B[Guarded revoke]
 B --> C[Postcondition: unchanged trigger and metadata]
 C --> D[Disposable automatic RLS test]
 D --> E[Separate hosted authorization]
```

## Steps
1. Candidate uses exact observed hash, trigger binding, five ACL entries, closed gates, administrator context, and restrictive REVOKE. Verify full non-ACL function catalog row, exact remaining ACL, full trigger catalog and gate row before commit. No automatic apply.
2. Disposable regression installs observed helper in a private rollback transaction, runs same review SQL, checks no browser/ordinary-creator execute and tests RLS on all three DDL forms. Fixture uses superuser only for event-trigger setup; production revocation requires function owner. CI pending.
3. Refresh baseline and advisors, obtain distinct authorization before hosted ACL correction; apply only candidate in migration transaction and re-read catalog/ACL, trigger, gate state and advisors. No hosted table creation solely for testing without separate authorization.
4. Auth leaked-password protection is available on Supabase Pro and above ([official password security documentation](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection)). Current subscription entitlement not verified. Confirm plan and authentication impact before enabling; no subscription change or auth configuration change authorized here. Review signup/reset errors and user manual if behavior changes.
5. Separately plan actual hosted two-account acceptance, recovery readiness and eventual activation.

No app/UI/filename/manual changes, deployment, provider action or production DDL. Existing closed gates remain intact. Disposable regression is not a full hosted DDL acceptance test.