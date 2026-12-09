-- 13D7N: INACTIVE AUTH TOKEN HOOK REVIEW DRAFT. NEVER APPLY AS-IS.
-- Requires separately reviewed, never-activated foundation and private guards.
-- No Auth management registration, no issuer pin, no Auth-admin invocation
-- grant, no user creation, no registry insert, no role membership.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $review$ BEGIN
 RAISE EXCEPTION '13D7N review draft: not authorized for execution';
END $review$;
DO $installer$ BEGIN
 IF current_user<>session_user THEN RAISE EXCEPTION 'Installer identity not pinned'; END IF;
END $installer$;
LOCK TABLE tw_attachment_http_private.registry IN ACCESS EXCLUSIVE MODE;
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
DO $preconditions$
DECLARE hook_owner oid := (SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_hook_owner');
BEGIN
 IF hook_owner IS NULL OR EXISTS(SELECT 1 FROM pg_roles WHERE oid=hook_owner
  AND (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls))
 OR EXISTS(SELECT 1 FROM pg_auth_members WHERE member=hook_owner
  OR (roleid=hook_owner AND member<>(SELECT oid FROM pg_roles WHERE rolname=current_user)))
 THEN RAISE EXCEPTION 'Unexpected hook owner attributes or membership'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='tw_attachment_http_private' AND p.proname='issue_machine_claims')
 OR EXISTS(SELECT 1 FROM pg_policy p WHERE (p.polrelid,p.polname) IN (
   (to_regclass('tw_attachment_http_private.registry'),'http_hook_registry_read'),
   (to_regclass('auth.users'),'http_hook_users_read'),
   (to_regclass('tw_identity.principals'),'http_hook_principals_read')))
 THEN RAISE EXCEPTION 'Hook function or policy conflict'; END IF;
 IF EXISTS(SELECT 1 FROM (VALUES ('tw_attachment_http_private.registry'),('auth.users'),('tw_identity.principals')) v(rel)
  LEFT JOIN pg_class c ON c.oid=to_regclass(v.rel)
  WHERE c.oid IS NULL OR c.relkind NOT IN ('r','p') OR NOT c.relrowsecurity)
 THEN RAISE EXCEPTION 'Missing RLS identity relation'; END IF;
END $preconditions$;
GRANT USAGE ON SCHEMA tw_attachment_http_private,auth,tw_identity TO tw_attachment_http_hook_owner;
GRANT SELECT(purpose,subject,enabled) ON tw_attachment_http_private.registry TO tw_attachment_http_hook_owner;
GRANT SELECT(id,email,email_confirmed_at,is_anonymous,banned_until,deleted_at) ON auth.users TO tw_attachment_http_hook_owner;
GRANT SELECT(id) ON tw_identity.principals TO tw_attachment_http_hook_owner;
CREATE POLICY http_hook_registry_read ON tw_attachment_http_private.registry FOR SELECT TO tw_attachment_http_hook_owner USING (true);
CREATE POLICY http_hook_users_read ON auth.users FOR SELECT TO tw_attachment_http_hook_owner USING (true);
CREATE POLICY http_hook_principals_read ON tw_identity.principals FOR SELECT TO tw_attachment_http_hook_owner USING (true);

create function tw_attachment_http_private.issue_machine_claims(event jsonb) returns jsonb
language plpgsql security definer stable set search_path='' as $f$
declare expected_issuer constant text:=NULL; -- unconfigured, denies all machine issuance
 c jsonb:=event->'claims'; m record; sub text:=event->>'user_id'; issued bigint; original_exp bigint; now_epoch bigint:=floor(extract(epoch from statement_timestamp()))::bigint;
begin
 if session_user<>'supabase_auth_admin' and current_setting('role',true) is distinct from 'supabase_auth_admin' then raise exception 'Hook denied' using errcode='42501';end if;
 if jsonb_typeof(c) is distinct from 'object' or sub is null or c->>'sub' is distinct from sub then raise exception 'Invalid hook event' using errcode='22023';end if;
 select purpose,subject,enabled into m from tw_attachment_http_private.registry where subject::text=sub;
 if not found then
  -- Ordinary identities retain their original claims, including normal expiry.
  if c->>'role' in ('tw_attachment_http_transfer','tw_attachment_http_cleanup') then raise exception 'Unregistered machine' using errcode='42501';end if;
  return jsonb_build_object('claims',c);
 end if;
 if (m.purpose in ('transfer','cleanup')) is not true or m.enabled is distinct from true or c->>'role' is distinct from 'authenticated' or
 (event->>'authentication_method' in ('password','token_refresh')) is not true or
 (expected_issuer is null or c->>'iss' is distinct from expected_issuer) or c->'aud' is distinct from '"authenticated"'::jsonb or c->'is_anonymous' is distinct from 'false'::jsonb or
 coalesce(c->>'session_id','') !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' or
 exists(select 1 from tw_identity.principals where id=m.subject) or
 not exists(select 1 from auth.users u where u.id=m.subject and u.email is not null and u.email_confirmed_at is not null and not u.is_anonymous and u.deleted_at is null and (u.banned_until is null or u.banned_until<statement_timestamp())) then
 raise exception 'Machine issuance denied' using errcode='42501';end if;
 if jsonb_typeof(c->'iat') is distinct from 'number' or jsonb_typeof(c->'exp') is distinct from 'number' or coalesce(c->>'iat','') !~ '^[0-9]{1,12}$' or coalesce(c->>'exp','') !~ '^[0-9]{1,12}$' then raise exception 'Machine expiry denied' using errcode='42501';end if;
 issued:=(c->>'iat')::bigint;original_exp:=(c->>'exp')::bigint;
 if issued>now_epoch or issued+300<=now_epoch or original_exp<=now_epoch or original_exp<=issued then raise exception 'Machine expiry denied' using errcode='42501';end if;
 c:=jsonb_set(c,'{role}',to_jsonb('tw_attachment_http_'||m.purpose));
 c:=jsonb_set(c,'{exp}',to_jsonb(least(original_exp,issued+300)));
 return jsonb_build_object('claims',c);
end $f$;

GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_hook_owner;
ALTER FUNCTION tw_attachment_http_private.issue_machine_claims(jsonb) OWNER TO tw_attachment_http_hook_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.issue_machine_claims(jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner;
REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_hook_owner;
-- Deliberately no schema USAGE or hook EXECUTE grant to supabase_auth_admin.
DO $verify_hook$
DECLARE
 f oid:=to_regprocedure('tw_attachment_http_private.issue_machine_claims(jsonb)')::oid;
 o oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_hook_owner');
 n oid;
BEGIN
 IF f IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=f AND p.proowner=o
   AND p.prosecdef AND p.provolatile='s' AND coalesce('search_path=""'=ANY(p.proconfig),false)
   AND pg_get_function_result(p.oid)='jsonb' AND NOT p.proretset)
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL
  aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND a.grantee<>o)
 THEN RAISE EXCEPTION 'Unexpected hook function contract or ACL'; END IF;
 FOR n IN SELECT oid FROM pg_namespace WHERE nspname IN ('public','auth','tw_identity','tw_attachment_http_private') LOOP
  IF has_schema_privilege(o,n,'CREATE') THEN RAISE EXCEPTION 'Unexpected hook schema CREATE'; END IF;
 END LOOP;
 IF has_function_privilege('supabase_auth_admin',f,'EXECUTE')
 OR has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 THEN RAISE EXCEPTION 'Hook phase must remain inactive'; END IF;
END $verify_hook$;
ROLLBACK;
