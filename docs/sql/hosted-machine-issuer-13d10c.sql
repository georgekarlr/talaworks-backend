-- 13D10C: issuer pin and private registered-subject eligibility scope.
-- No live issuance, hook registration, machine accounts or Auth-table
-- grants/policies. Hosted Auth relations are owned by supabase_auth_admin;
-- postgres cannot SET ROLE to that owner in the discovered environment.
-- Do not bypass Auth RLS with an administrator-owned definer.
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $install$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres'
 THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry IN ACCESS EXCLUSIVE MODE;
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles r ON r.oid=a.roleid JOIN pg_catalog.pg_roles m ON m.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner') AND m.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=2 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles r ON r.oid=a.roleid WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'))=2) THEN RAISE EXCEPTION 'Unexpected owner membership';END IF;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR pg_catalog.has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles r WHERE r.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_catalog.pg_has_role('authenticator',r.oid,'MEMBER'))
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL pg_catalog.jsonb_each(pg_catalog.to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Foundation not disabled';END IF;
 IF EXISTS(
 SELECT 1 FROM (VALUES ('tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint)','tw_attachment_http_guard_owner',false,'i'),
 ('tw_attachment_http_private.machine_claims_ok(text,jsonb)','tw_attachment_http_guard_owner',true,'s'),
 ('tw_attachment_http_private.machine_ok(text)','tw_attachment_http_guard_owner',true,'s'),
 ('tw_attachment_http_private.issue_machine_claims(jsonb)','tw_attachment_http_hook_owner',true,'s')) v(signature,owner_name,definer,volatility)
 LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(v.signature)
 WHERE p.oid IS NULL OR p.proowner IS DISTINCT FROM (SELECT oid FROM pg_catalog.pg_roles WHERE rolname=v.owner_name)
 OR p.prosecdef IS DISTINCT FROM v.definer OR p.provolatile::text IS DISTINCT FROM v.volatility
 OR coalesce('search_path=""'=ANY(p.proconfig),false) IS NOT TRUE
 OR EXISTS(SELECT 1 FROM pg_catalog.aclexplode(coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))) a WHERE a.grantee<>p.proowner)
) THEN RAISE EXCEPTION 'Unexpected disabled machine function contract';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_class WHERE oid='tw_identity.principals'::regclass AND relrowsecurity AND relowner=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname=current_user))
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_policy WHERE polrelid='tw_identity.principals'::regclass)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_policy WHERE polrelid='tw_attachment_http_private.registry'::regclass AND polname<>'http_hook_registry_read')
 THEN RAISE EXCEPTION 'Unexpected identity policy baseline';END IF;

 -- The private roles can see only principal IDs that appear in the
 -- private machine registry. No email/password/session/ordinary account
 -- columns, no machine role direct table access.
 GRANT SELECT(purpose,subject,enabled) ON tw_attachment_http_private.registry TO tw_attachment_http_guard_owner;
 CREATE POLICY http_guard_registry_read ON tw_attachment_http_private.registry FOR SELECT TO tw_attachment_http_guard_owner USING (true);
 GRANT USAGE ON SCHEMA tw_identity TO tw_attachment_http_hook_owner;
 GRANT SELECT(id) ON tw_identity.principals TO tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
 CREATE POLICY http_machine_registered_principal_read ON tw_identity.principals
 FOR SELECT TO tw_attachment_http_guard_owner,tw_attachment_http_hook_owner
 USING (EXISTS(SELECT 1 FROM tw_attachment_http_private.registry m WHERE m.subject=principals.id));

 -- Pin issuer to the existing Worker's configured Supabase origin. The
 -- inner and outer guards and registered-subject hook branch stay denied.
 -- Role SET and schema CREATE are transaction-scoped solely for replacing
 -- owned function definitions, restored before commit.
 GRANT tw_attachment_http_guard_owner,tw_attachment_http_hook_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
 IF NOT pg_catalog.pg_has_role('postgres','tw_attachment_http_guard_owner','SET') OR NOT pg_catalog.pg_has_role('postgres','tw_attachment_http_hook_owner','SET')
 THEN RAISE EXCEPTION 'Temporary installer SET unavailable';END IF;
 GRANT CREATE ON SCHEMA tw_identity,tw_attachment_http_private TO tw_attachment_http_guard_owner;
 GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_hook_owner;
 SET LOCAL ROLE tw_attachment_http_guard_owner;
 CREATE OR REPLACE FUNCTION tw_identity.attachment_http_claims_match(
  connection_login text, effective_role text, expected_role text, claims jsonb,
  registered_subject uuid, active_session uuid, registry_enabled boolean,
  account_active boolean, session_active boolean, now_epoch bigint
) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO '' AS $fn$
SELECT coalesce(
  connection_login='authenticator'
  and effective_role=expected_role
  and expected_role in ('tw_attachment_http_transfer','tw_attachment_http_cleanup')
  and claims->>'role'=expected_role
  and claims->>'iss'='https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'::text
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
 create or replace function tw_attachment_http_private.machine_claims_ok(p_purpose text,c jsonb) returns boolean
language plpgsql security definer stable set search_path='' as $f$
declare expected_issuer constant text:='https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1';
 issuance_enabled constant boolean:=false;
 r record; expected_role text; now_epoch bigint:=floor(extract(epoch from statement_timestamp()))::bigint;
begin
 if not issuance_enabled or expected_issuer is null then return false;end if;
 if p_purpose not in ('transfer','cleanup') or p_purpose is null or c->>'iss' is distinct from expected_issuer then return false;end if;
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
 RESET ROLE;
 SET LOCAL ROLE tw_attachment_http_hook_owner;
 create or replace function tw_attachment_http_private.issue_machine_claims(event jsonb) returns jsonb
language plpgsql security definer stable set search_path='' as $f$
declare expected_issuer constant text:='https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1';
 issuance_enabled constant boolean:=false; -- separate activation required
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
 if not issuance_enabled or expected_issuer is null then raise exception 'Machine issuance denied' using errcode='42501';end if;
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
 RESET ROLE;
 REVOKE CREATE ON SCHEMA tw_identity,tw_attachment_http_private FROM tw_attachment_http_guard_owner;
 REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_hook_owner;
 REVOKE tw_attachment_http_guard_owner,tw_attachment_http_hook_owner FROM postgres GRANTED BY postgres RESTRICT;
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles r ON r.oid=a.roleid JOIN pg_catalog.pg_roles m ON m.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner') AND m.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=2 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles r ON r.oid=a.roleid WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'))=2) THEN RAISE EXCEPTION 'Installer memberships not restored';END IF;
 IF EXISTS(
 SELECT 1 FROM (VALUES ('tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint)','tw_attachment_http_guard_owner',false,'i'),
 ('tw_attachment_http_private.machine_claims_ok(text,jsonb)','tw_attachment_http_guard_owner',true,'s'),
 ('tw_attachment_http_private.machine_ok(text)','tw_attachment_http_guard_owner',true,'s'),
 ('tw_attachment_http_private.issue_machine_claims(jsonb)','tw_attachment_http_hook_owner',true,'s')) v(signature,owner_name,definer,volatility)
 LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(v.signature)
 WHERE p.oid IS NULL OR p.proowner IS DISTINCT FROM (SELECT oid FROM pg_catalog.pg_roles WHERE rolname=v.owner_name)
 OR p.prosecdef IS DISTINCT FROM v.definer OR p.provolatile::text IS DISTINCT FROM v.volatility
 OR coalesce('search_path=""'=ANY(p.proconfig),false) IS NOT TRUE
 OR EXISTS(SELECT 1 FROM pg_catalog.aclexplode(coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))) a WHERE a.grantee<>p.proowner)
) THEN RAISE EXCEPTION 'Unexpected disabled machine function contract';END IF;
 IF EXISTS(SELECT 1 FROM pg_catalog.pg_roles r CROSS JOIN pg_catalog.pg_namespace n WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner') AND n.nspname IN ('public','auth','tw_identity','tw_attachment_http_private') AND pg_catalog.has_schema_privilege(r.oid,n.oid,'CREATE'))
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR pg_catalog.has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 THEN RAISE EXCEPTION 'Machine foundation must stay inactive';END IF;
END $install$;
