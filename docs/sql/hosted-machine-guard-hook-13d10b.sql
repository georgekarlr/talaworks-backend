-- 13D10B: additive disabled private guard and token hook definitions.
-- PostgreSQL 17 creator grants are ADMIN true / SET false / INHERIT false.
-- Grant the installer temporary SET access only within the atomic migration,
-- then revoke the installer-issued membership, preserving original grants.
-- No Auth table grants, Auth hook registration, issuer, machine identity,
-- operational caller access, public RPC or storage gate changes.
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $install$
DECLARE
 installer oid := (SELECT oid FROM pg_roles WHERE rolname=current_user);
 candidate oid[];
 ns oid := to_regnamespace('tw_attachment_http_private');
 registry oid := to_regclass('tw_attachment_http_private.registry');
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer'; END IF;
 LOCK TABLE tw_attachment_http_private.registry IN ACCESS EXCLUSIVE MODE;
 IF EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL pg_catalog.jsonb_each(pg_catalog.to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb) OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname IN ('tw_attachment_api_login','tw_attachment_cleanup_login') AND rolcanlogin) THEN RAISE EXCEPTION 'Storage gates or legacy login not disabled'; END IF;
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

IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles r ON r.oid=a.roleid JOIN pg_catalog.pg_roles m ON m.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner') AND m.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=2 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles r ON r.oid=a.roleid WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'))=2) THEN RAISE EXCEPTION 'Unexpected installer membership baseline';END IF;
-- Only new registry read access for hook owner's unregistered-user
-- pass-through branch. Auth/principal permissions intentionally deferred.
GRANT USAGE ON SCHEMA tw_attachment_http_private,tw_identity TO tw_attachment_http_guard_owner;
GRANT USAGE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_hook_owner;
GRANT SELECT(purpose,subject,enabled) ON tw_attachment_http_private.registry TO tw_attachment_http_hook_owner;
CREATE POLICY http_hook_registry_read ON tw_attachment_http_private.registry FOR SELECT TO tw_attachment_http_hook_owner USING (true);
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
declare expected_issuer constant text:=NULL;
 r record; expected_role text; now_epoch bigint:=floor(extract(epoch from statement_timestamp()))::bigint;
begin
 if expected_issuer is null then return false;end if;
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
language plpgsql stable security definer set search_path='' as $f$
declare issuance_enabled constant boolean:=false;
begin
 if not issuance_enabled then return false;end if;
 return tw_attachment_http_private.machine_claims_ok(p_purpose,auth.jwt());
end $f$;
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
 if expected_issuer is null then raise exception 'Machine issuance denied' using errcode='42501';end if;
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
-- Revoke as original owner before ownership transfer.
REVOKE ALL ON FUNCTION tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint),
 tw_attachment_http_private.machine_claims_ok(text,jsonb),
 tw_attachment_http_private.machine_ok(text),
 tw_attachment_http_private.issue_machine_claims(jsonb)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
GRANT tw_attachment_http_guard_owner,tw_attachment_http_hook_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
IF NOT pg_catalog.pg_has_role('postgres','tw_attachment_http_guard_owner','SET') OR NOT pg_catalog.pg_has_role('postgres','tw_attachment_http_hook_owner','SET')
 THEN RAISE EXCEPTION 'Temporary installer SET unavailable';END IF;
GRANT CREATE ON SCHEMA tw_identity,tw_attachment_http_private TO tw_attachment_http_guard_owner;
GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_hook_owner;
ALTER FUNCTION tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint) OWNER TO tw_attachment_http_guard_owner;
ALTER FUNCTION tw_attachment_http_private.machine_claims_ok(text,jsonb) OWNER TO tw_attachment_http_guard_owner;
ALTER FUNCTION tw_attachment_http_private.machine_ok(text) OWNER TO tw_attachment_http_guard_owner;
ALTER FUNCTION tw_attachment_http_private.issue_machine_claims(jsonb) OWNER TO tw_attachment_http_hook_owner;
REVOKE CREATE ON SCHEMA tw_identity,tw_attachment_http_private FROM tw_attachment_http_guard_owner;
REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_hook_owner;
REVOKE tw_attachment_http_guard_owner,tw_attachment_http_hook_owner FROM postgres GRANTED BY postgres RESTRICT;
IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles r ON r.oid=a.roleid JOIN pg_catalog.pg_roles m ON m.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner') AND m.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=2 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles r ON r.oid=a.roleid WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'))=2) THEN RAISE EXCEPTION 'Installer memberships must be restored';END IF;
-- Atomic installation invariants; not a separate post-install test.
DECLARE
 f record; role_id oid;
BEGIN
 FOR f IN SELECT p.oid,p.proowner,p.prosecdef,p.provolatile,p.proconfig,v.owner_name,v.definer,v.volatility
 FROM (VALUES ('tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint)','tw_attachment_http_guard_owner',false,'i'),
 ('tw_attachment_http_private.machine_claims_ok(text,jsonb)','tw_attachment_http_guard_owner',true,'s'),
 ('tw_attachment_http_private.machine_ok(text)','tw_attachment_http_guard_owner',true,'s'),
 ('tw_attachment_http_private.issue_machine_claims(jsonb)','tw_attachment_http_hook_owner',true,'s'))
 v(signature,owner_name,definer,volatility)
 LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(v.signature)
 LOOP
 IF f.oid IS NULL OR f.proowner IS DISTINCT FROM (SELECT oid FROM pg_catalog.pg_roles WHERE rolname=f.owner_name)
 OR f.prosecdef IS DISTINCT FROM f.definer OR f.provolatile::text IS DISTINCT FROM f.volatility
 OR coalesce('search_path=""'=ANY(f.proconfig),false) IS NOT TRUE
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_proc p CROSS JOIN LATERAL pg_catalog.aclexplode(coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))) a WHERE p.oid=f.oid AND a.grantee<>f.proowner)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner') AND pg_catalog.has_function_privilege(r.oid,f.oid,'EXECUTE'))
 THEN RAISE EXCEPTION 'Unexpected machine function permission or definition';END IF;
 END LOOP;
 FOR role_id IN SELECT oid FROM pg_catalog.pg_roles WHERE rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner') LOOP
 IF EXISTS(SELECT 1 FROM pg_catalog.pg_namespace n WHERE n.nspname IN ('public','auth','tw_identity','tw_attachment_http_private') AND pg_catalog.has_schema_privilege(role_id,n.oid,'CREATE'))
 THEN RAISE EXCEPTION 'Unexpected machine owner schema CREATE';END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR pg_catalog.has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles r WHERE r.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_catalog.pg_has_role('authenticator',r.oid,'MEMBER'))
 THEN RAISE EXCEPTION 'Machine hook must remain inactive';END IF;
END;
END $install$;
