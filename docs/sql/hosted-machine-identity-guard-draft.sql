-- 13D7M: PRIVATE IDENTITY GUARD REVIEW DRAFT. NEVER APPLY AS-IS.
-- Requires a separately reviewed, installed, never-activated 13D7L foundation.
-- No hook registration, identity subjects, caller membership, public RPCs,
-- canonical replacements, storage permissions or business row changes.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $review$ BEGIN
 RAISE EXCEPTION '13D7M review draft: not authorized for execution';
END $review$;
DO $installer$ BEGIN
 IF current_user<>session_user THEN RAISE EXCEPTION 'Installer identity not pinned'; END IF;
END $installer$;
LOCK TABLE tw_attachment_http_private.registry IN ACCESS EXCLUSIVE MODE;
DO $inert$
DECLARE
 installer oid := (SELECT oid FROM pg_roles WHERE rolname=current_user);
 candidate oid[];
 ns oid := to_regnamespace('tw_attachment_http_private');
 registry oid := to_regclass('tw_attachment_http_private.registry');
BEGIN
 SELECT array_agg(oid ORDER BY oid) INTO candidate FROM pg_roles
 WHERE rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner');
 IF coalesce(cardinality(candidate),0)<>6 OR EXISTS (
  SELECT 1 FROM pg_roles WHERE oid=ANY(candidate)
  AND (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls)
 ) THEN RAISE EXCEPTION 'Unexpected machine role attributes'; END IF;
 -- PostgreSQL 16+ can give a non-superuser role creator an administrative
 -- membership automatically. Only the reviewed installer can be its member.
 -- Actual creator memberships and admin/set/inherit options need private review.
 IF EXISTS (SELECT 1 FROM pg_auth_members m
   WHERE m.member=ANY(candidate)
   OR (m.roleid=ANY(candidate) AND m.member<>installer)
 ) THEN RAISE EXCEPTION 'Unexpected candidate role membership'; END IF;
 IF ns IS NULL OR registry IS NULL OR NOT EXISTS(
   SELECT 1 FROM pg_namespace WHERE oid=ns AND nspowner=installer
 ) OR NOT EXISTS (
   SELECT 1 FROM pg_class WHERE oid=registry AND relnamespace=ns
    AND relowner=installer AND relkind='r' AND relrowsecurity
    AND NOT relforcerowsecurity
 ) THEN RAISE EXCEPTION 'Unexpected registry or namespace ownership'; END IF;
 IF EXISTS(SELECT 1 FROM pg_namespace n CROSS JOIN LATERAL
  aclexplode(coalesce(n.nspacl,acldefault('n',n.nspowner))) a
  WHERE n.oid=ns AND a.grantee<>installer)
 OR EXISTS(SELECT 1 FROM pg_class c CROSS JOIN LATERAL
  aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a
  WHERE c.oid=registry AND a.grantee<>installer)
 OR EXISTS(SELECT 1 FROM pg_attribute c CROSS JOIN LATERAL aclexplode(c.attacl) a
  WHERE c.attrelid=registry AND a.grantee<>installer)
 THEN RAISE EXCEPTION 'Unexpected direct registry or schema grant'; END IF;
 IF EXISTS(SELECT 1 FROM pg_policy WHERE polrelid=registry)
 OR EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid=registry AND NOT tgisinternal)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 THEN RAISE EXCEPTION 'Registry must be empty without added policies or triggers'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE (n.nspname='public' AND left(p.proname,19)='tw_attachment_http_')
   OR (n.nspname='tw_identity' AND p.proname='attachment_http_claims_match')
   OR n.oid=ns)
 THEN RAISE EXCEPTION 'Machine function installation is outside this phase'; END IF;
END $inert$;
-- Inspect actual existing Auth/canonical ownership, policies, defaults and
-- installer rights privately before approving even these narrow grants.
DO $preconditions$
BEGIN
 IF EXISTS (
   SELECT 1 FROM (VALUES ('auth.users'),('auth.sessions'),('tw_identity.principals')) v(rel)
   LEFT JOIN pg_class c ON c.oid=to_regclass(v.rel)
   WHERE c.oid IS NULL OR c.relkind NOT IN ('r','p') OR NOT c.relrowsecurity
 ) THEN RAISE EXCEPTION 'Required identity relation RLS baseline missing'; END IF;
 IF to_regprocedure('auth.jwt()') IS NULL OR EXISTS(
   SELECT 1 FROM pg_policy p WHERE (p.polrelid,p.polname) IN (
    (to_regclass('auth.users'),'http_guard_users_read'),
    (to_regclass('auth.sessions'),'http_guard_sessions_read'),
    (to_regclass('tw_identity.principals'),'http_guard_principals_read')
   )
 ) THEN RAISE EXCEPTION 'Guard dependency missing or policy conflict'; END IF;
END $preconditions$;
GRANT USAGE ON SCHEMA tw_attachment_http_private,tw_identity,auth TO tw_attachment_http_guard_owner;
GRANT SELECT(purpose,subject,enabled) ON tw_attachment_http_private.registry TO tw_attachment_http_guard_owner;
GRANT SELECT(id,email,email_confirmed_at,is_anonymous,banned_until,deleted_at) ON auth.users TO tw_attachment_http_guard_owner;
GRANT SELECT(id,user_id,created_at,not_after) ON auth.sessions TO tw_attachment_http_guard_owner;
GRANT SELECT(id) ON tw_identity.principals TO tw_attachment_http_guard_owner;
CREATE POLICY http_guard_registry_read ON tw_attachment_http_private.registry FOR SELECT TO tw_attachment_http_guard_owner USING (true);
CREATE POLICY http_guard_users_read ON auth.users FOR SELECT TO tw_attachment_http_guard_owner USING (true);
CREATE POLICY http_guard_sessions_read ON auth.sessions FOR SELECT TO tw_attachment_http_guard_owner USING (true);
CREATE POLICY http_guard_principals_read ON tw_identity.principals FOR SELECT TO tw_attachment_http_guard_owner USING (true);
GRANT EXECUTE ON FUNCTION auth.jwt() TO tw_attachment_http_guard_owner;

-- Exact reviewed fixture signatures; pure predicate denies all with NULL
-- issuer. No deployment-specific issuer or key material stored in this draft.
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
  and claims->>'iss'=NULL::text /* deliberately unconfigured; deny until reviewed private issuer pin */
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
create function tw_attachment_http_private.machine_claims_ok(p_purpose text,c jsonb) returns boolean
language plpgsql security definer stable set search_path='' as $f$
declare r record; expected_role text; now_epoch bigint:=floor(extract(epoch from statement_timestamp()))::bigint;
begin
 if p_purpose not in ('transfer','cleanup') or p_purpose is null then return false;end if;
 expected_role:='tw_attachment_http_'||p_purpose;
 if session_user<>'authenticator' or current_setting('role',true) is distinct from expected_role then return false;end if;
 select m.subject,m.enabled,u.id as account_id,u.email is not null and u.email_confirmed_at is not null and not u.is_anonymous and u.deleted_at is null and (u.banned_until is null or u.banned_until<statement_timestamp()) as account_active,s.id as active_session,s.created_at is not null and (s.not_after is null or s.not_after>statement_timestamp()) as session_active
 into r from tw_attachment_http_private.registry m
 join auth.users u on u.id=m.subject
 join auth.sessions s on s.user_id=u.id and s.id::text=c->>'session_id'
 where m.purpose=p_purpose and m.subject::text=c->>'sub' and not exists(select 1 from tw_identity.principals p where p.id=m.subject);
 if not found then return false;end if;
 return tw_identity.attachment_http_claims_match(session_user,current_setting('role',true),expected_role,c,r.subject,r.active_session,r.enabled,r.account_active,r.session_active,now_epoch);
end $f$;
create function tw_attachment_http_private.machine_ok(p_purpose text) returns boolean
language sql stable security definer set search_path='' as $f$
 select tw_attachment_http_private.machine_claims_ok(p_purpose,auth.jwt())
$f$;

-- Transfer ownership requires CREATE on destination schema for the new owner
-- under ordinary PostgreSQL rules. Transaction-scoped preparation only;
-- review installer membership/DDL rights and revoke CREATE before commit.
GRANT CREATE ON SCHEMA tw_identity,tw_attachment_http_private TO tw_attachment_http_guard_owner;
ALTER FUNCTION tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint) OWNER TO tw_attachment_http_guard_owner;
REVOKE ALL ON FUNCTION tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint) FROM PUBLIC, anon, authenticated, service_role, authenticator, supabase_auth_admin, tw_attachment_http_transfer, tw_attachment_http_cleanup, tw_attachment_http_owner, tw_attachment_http_cleanup_owner, tw_attachment_http_hook_owner;
ALTER FUNCTION tw_attachment_http_private.machine_claims_ok(text,jsonb) OWNER TO tw_attachment_http_guard_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.machine_claims_ok(text,jsonb) FROM PUBLIC, anon, authenticated, service_role, authenticator, supabase_auth_admin, tw_attachment_http_transfer, tw_attachment_http_cleanup, tw_attachment_http_owner, tw_attachment_http_cleanup_owner, tw_attachment_http_hook_owner;
ALTER FUNCTION tw_attachment_http_private.machine_ok(text) OWNER TO tw_attachment_http_guard_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.machine_ok(text) FROM PUBLIC, anon, authenticated, service_role, authenticator, supabase_auth_admin, tw_attachment_http_transfer, tw_attachment_http_cleanup, tw_attachment_http_owner, tw_attachment_http_cleanup_owner, tw_attachment_http_hook_owner;
REVOKE CREATE ON SCHEMA tw_identity,tw_attachment_http_private FROM tw_attachment_http_guard_owner;

-- No EXECUTE grants to transfer/cleanup callers or operation owners in this
-- stage. Raw claims helper must not become a caller-facing interface.
DO $verify$
DECLARE
 owner_id oid := (SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_guard_owner');
 f oid; expected_definer boolean; n oid;
BEGIN
 FOR f,expected_definer IN SELECT to_regprocedure(v.signature)::oid,v.definer FROM (VALUES
 ('tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint)',false),
 ('tw_attachment_http_private.machine_claims_ok(text,jsonb)',true),
 ('tw_attachment_http_private.machine_ok(text)',true)
 ) v(signature,definer) LOOP
  IF f IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=f
   AND p.proowner=owner_id AND p.prosecdef=expected_definer
   AND coalesce('search_path=""'=ANY(p.proconfig),false))
  THEN RAISE EXCEPTION 'Unexpected guard owner or security mode'; END IF;
  IF EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL
    aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
    WHERE p.oid=f AND a.grantee<>owner_id)
  THEN RAISE EXCEPTION 'Unexpected guard ACL'; END IF;
 END LOOP;
 FOR n IN SELECT oid FROM pg_namespace WHERE nspname IN ('public','tw_identity','tw_attachment_http_private','auth') LOOP
  IF has_schema_privilege(owner_id,n,'CREATE') THEN RAISE EXCEPTION 'Unexpected guard schema creation privilege'; END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM pg_roles p WHERE p.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup')
    AND pg_has_role('authenticator',p.oid,'MEMBER'))
 THEN RAISE EXCEPTION 'Guard phase must remain inactive'; END IF;
END $verify$;
ROLLBACK;
