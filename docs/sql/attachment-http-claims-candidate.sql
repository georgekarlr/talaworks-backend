-- DESIGN CANDIDATE ONLY. Not an applied migration. No public RPC or grants to machine roles.
-- A production migration must use a reviewed non-login owner with narrowly granted
-- auth-session/account column access, not postgres or a broad service role.
-- Existing SQL login guards remain unchanged. No machine identities are seeded.
-- The pure predicate receives trusted DB-derived inputs from a future private guard;
-- it is NOT a public authorization endpoint and must never receive browser inputs.
-- Future guard obtains connection_login=session_user, effective_role=current_setting('role',true),
-- claims=auth.jwt(), subject from an operator-only registry, active_session from auth.sessions,
-- account status from auth.users, and now_epoch from statement time.
-- Registry is separate per purpose, contains only explicitly provisioned machine UUIDs,
-- requires active membership and excludes normal TalaWorks principals.
-- Do not deploy until actual token issuance, owner, grants and revocation are proven.
CREATE FUNCTION tw_identity.attachment_http_claims_match(
  connection_login text, effective_role text, expected_role text, claims jsonb,
  registered_subject uuid, active_session uuid, registry_enabled boolean,
  account_active boolean, session_active boolean, now_epoch bigint
) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO '' AS $fn$
SELECT coalesce(
  connection_login='authenticator'
  and effective_role=expected_role
  and expected_role in ('tw_attachment_http_transfer','tw_attachment_http_cleanup')
  and claims->>'role'=expected_role
  and claims->>'iss'='https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'
  and claims->'aud'='"authenticated"'::jsonb
  and claims->'is_anonymous'='false'::jsonb
  and claims->>'sub'=registered_subject::text
  and claims->>'session_id'=active_session::text
  and registry_enabled and account_active and session_active
  and jsonb_typeof(claims->'iat')='number' and jsonb_typeof(claims->'exp')='number'
  and (claims->>'iat') ~ '^[0-9]{1,12}$' and (claims->>'exp') ~ '^[0-9]{1,12}$'
  and case when (claims->>'iat') ~ '^[0-9]{1,12}$' and (claims->>'exp') ~ '^[0-9]{1,12}$'
    then (claims->>'iat')::bigint <= now_epoch and (claims->>'exp')::bigint > now_epoch
      and (claims->>'exp')::bigint-(claims->>'iat')::bigint between 1 and 300
    else false end
,false);
$fn$;
REVOKE ALL ON FUNCTION tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint)
FROM PUBLIC, anon, authenticated;
-- No EXECUTE grants; no operation wrappers or Auth hook in this candidate.
