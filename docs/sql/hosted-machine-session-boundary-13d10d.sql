-- 13D10D: reuse the existing canonical live-session boundary.
-- No new SECURITY DEFINER helper or Auth table permission/policy changes.
-- The pre-existing actor() is retained with exact ownership and a stricter
-- deleted-account condition; active ordinary user semantics unchanged.
-- Machine issuance and operation guards remain hard-denied.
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
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid='tw_identity.actor()'::regprocedure
 AND p.proowner=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='postgres') AND p.prosecdef AND p.provolatile='s'
 AND coalesce('search_path=""'=ANY(p.proconfig),false)
 AND p.prorettype='uuid'::regtype AND NOT p.proretset
 AND pg_catalog.btrim(p.prosrc,E' \n\r\t')=$old$declare a uuid:=auth.uid();
begin
 if a is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false)
 or not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id
   where u.id=a and u.email_confirmed_at is not null and u.email is not null and not u.is_anonymous
   and (u.banned_until is null or u.banned_until<now())
   and s.created_at is not null and s.id::text=auth.jwt()->>'session_id' and (s.not_after is null or s.not_after>now()))
 or exists(select 1 from tw_identity.principals p where p.id=a and p.state<>'active')
 then raise exception 'Verified session required' using errcode='42501'; end if;
 return a;
end$old$
 AND p.proacl::text='{postgres=X/postgres}')
 OR pg_catalog.to_regprocedure('tw_attachment_http_private.registered_session_matches(uuid,jsonb)') IS NOT NULL
 THEN RAISE EXCEPTION 'Unexpected canonical actor or helper baseline';END IF;
 -- No new privilege path around Auth RLS: preserve the already deployed
 -- canonical validator and strengthen the single account predicate.
 CREATE OR REPLACE FUNCTION tw_identity.actor() RETURNS uuid
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $actor$
declare a uuid:=auth.uid();
begin
 if a is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false)
 or not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id
   where u.id=a and u.deleted_at is null and u.email_confirmed_at is not null and u.email is not null and not u.is_anonymous
   and (u.banned_until is null or u.banned_until<now())
   and s.created_at is not null and s.id::text=auth.jwt()->>'session_id' and (s.not_after is null or s.not_after>now()))
 or exists(select 1 from tw_identity.principals p where p.id=a and p.state<>'active')
 then raise exception 'Verified session required' using errcode='42501'; end if;
 return a;
end
$actor$;
 GRANT EXECUTE ON FUNCTION tw_identity.actor() TO tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

 -- SECURITY INVOKER: only the two existing non-login function owners
 -- can call this helper. It can use only their registry/ID eligibility
 -- access and the existing canonical actor validator, not raw Auth data.
 CREATE FUNCTION tw_attachment_http_private.registered_session_matches(p_subject uuid,c jsonb)
 RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER VOLATILE SET search_path='' AS $session$
 DECLARE
  original_claim text:=current_setting('request.jwt.claim',true);
  original_claims text:=current_setting('request.jwt.claims',true);
  original_sub text:=current_setting('request.jwt.claim.sub',true);
  original_machine text:=current_setting('tw.http_machine_claims',true);
  purpose text; expected_role text; effective_claims jsonb; validated uuid;
 BEGIN
  IF p_subject IS NULL OR jsonb_typeof(c) IS DISTINCT FROM 'object'
  OR c->>'sub' IS DISTINCT FROM p_subject::text
  OR c->>'iss' IS DISTINCT FROM 'https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'
  OR c->'aud' IS DISTINCT FROM '"authenticated"'::jsonb
  OR c->'is_anonymous' IS DISTINCT FROM 'false'::jsonb
  OR coalesce(c->>'session_id','') !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
  THEN RETURN false;END IF;
  SELECT m.purpose INTO purpose FROM tw_attachment_http_private.registry m WHERE m.subject=p_subject AND m.enabled IS TRUE;
  IF NOT FOUND OR EXISTS(SELECT 1 FROM tw_identity.principals WHERE id=p_subject) THEN RETURN false;END IF;
  IF current_user='tw_attachment_http_guard_owner' THEN
   expected_role:='tw_attachment_http_'||purpose;
   IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM expected_role
   OR c->>'role' IS DISTINCT FROM expected_role THEN RETURN false;END IF;
   -- Only exact original authenticated gateway claims or the claims saved
   -- by the future private operation wrapper before actor binding. The
   -- latter GUC is a trusted internal context, never a browser parameter.
   effective_claims:=coalesce(nullif(original_claim,''),nullif(original_claims,''))::jsonb;
   IF c IS DISTINCT FROM effective_claims AND c IS DISTINCT FROM nullif(original_machine,'')::jsonb THEN RETURN false;END IF;
  ELSIF current_user='tw_attachment_http_hook_owner' THEN
   IF (session_user<>'supabase_auth_admin' AND current_setting('role',true) IS DISTINCT FROM 'supabase_auth_admin')
   OR c->>'role' IS DISTINCT FROM 'authenticated' THEN RETURN false;END IF;
   -- Trusted Auth hook event is the only source; hook remains unregistered.
  ELSE RETURN false;END IF;
  -- auth.jwt() in this project prefers the legacy singular GUC; set all
  -- three claim locations consistently and restore their original values.
  -- Exception block rolls back local changes on validation failure.
  PERFORM set_config('request.jwt.claim',c::text,true);
  PERFORM set_config('request.jwt.claims',c::text,true);
  PERFORM set_config('request.jwt.claim.sub',p_subject::text,true);
  validated:=tw_identity.actor();
  PERFORM set_config('request.jwt.claim',coalesce(original_claim,''),true);
  PERFORM set_config('request.jwt.claims',coalesce(original_claims,''),true);
  PERFORM set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
  RETURN validated IS NOT DISTINCT FROM p_subject;
 EXCEPTION WHEN OTHERS THEN RETURN false;
 END $session$;
 REVOKE ALL ON FUNCTION tw_attachment_http_private.registered_session_matches(uuid,jsonb)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
 GRANT EXECUTE ON FUNCTION tw_attachment_http_private.registered_session_matches(uuid,jsonb) TO tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

 -- Existing owners only: temporary installer SET and schema CREATE
 -- permissions restored before commit. No Auth role assumption.
 GRANT tw_attachment_http_guard_owner,tw_attachment_http_hook_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
 IF NOT pg_catalog.pg_has_role('postgres','tw_attachment_http_guard_owner','SET') OR NOT pg_catalog.pg_has_role('postgres','tw_attachment_http_hook_owner','SET')
 THEN RAISE EXCEPTION 'Temporary installer SET unavailable';END IF;
 GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
 SET LOCAL ROLE tw_attachment_http_guard_owner;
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
 select m.subject,m.enabled into r from tw_attachment_http_private.registry m
 where m.purpose=p_purpose and m.subject::text=c->>'sub'
 and not exists(select 1 from tw_identity.principals p where p.id=m.subject);
 if not found or r.enabled is distinct from true or coalesce(c->>'session_id','') !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' then return false;end if;
 if tw_identity.attachment_http_claims_match(session_user,current_setting('role',true),expected_role,c,r.subject,(c->>'session_id')::uuid,r.enabled,true,true,now_epoch) is distinct from true then return false;end if;
 -- The existing actor validator establishes live account AND exact session;
 -- the predicate alone, including the placeholder booleans above, never
 -- authorizes an operation. Both checks must succeed.
 return tw_attachment_http_private.registered_session_matches(r.subject,c) is true;
end $f$;
 CREATE OR REPLACE FUNCTION tw_attachment_http_private.machine_ok(p_purpose text) RETURNS boolean
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $f$
 DECLARE issuance_enabled constant boolean:=false;
 c jsonb;
 BEGIN
  IF NOT issuance_enabled THEN RETURN false;END IF;
  c:=coalesce(nullif(current_setting('request.jwt.claim',true),''),nullif(current_setting('request.jwt.claims',true),''))::jsonb;
  RETURN tw_attachment_http_private.machine_claims_ok(p_purpose,c) IS TRUE;
 END $f$;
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
 tw_attachment_http_private.registered_session_matches(m.subject,c) is distinct from true then
 raise exception 'Machine issuance denied' using errcode='42501';end if;
 if jsonb_typeof(c->'iat') is distinct from 'number' or jsonb_typeof(c->'exp') is distinct from 'number' or coalesce(c->>'iat','') !~ '^[0-9]{1,12}$' or coalesce(c->>'exp','') !~ '^[0-9]{1,12}$' then raise exception 'Machine expiry denied' using errcode='42501';end if;
 issued:=(c->>'iat')::bigint;original_exp:=(c->>'exp')::bigint;
 if issued>now_epoch or issued+300<=now_epoch or original_exp<=now_epoch or original_exp<=issued then raise exception 'Machine expiry denied' using errcode='42501';end if;
 c:=jsonb_set(c,'{role}',to_jsonb('tw_attachment_http_'||m.purpose));
 c:=jsonb_set(c,'{exp}',to_jsonb(least(original_exp,issued+300)));
 return jsonb_build_object('claims',c);
end $f$;
 RESET ROLE;
 REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
 REVOKE tw_attachment_http_guard_owner,tw_attachment_http_hook_owner FROM postgres GRANTED BY postgres RESTRICT;
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles r ON r.oid=a.roleid JOIN pg_catalog.pg_roles m ON m.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner') AND m.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=2 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles r ON r.oid=a.roleid WHERE r.rolname IN ('tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'))=2) THEN RAISE EXCEPTION 'Installer memberships not restored';END IF;
 -- Atomic installation invariants, no separate post-migration checks.
 IF EXISTS(SELECT 1 FROM pg_catalog.pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role','authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner')
 AND (pg_catalog.has_function_privilege(r.oid,'tw_identity.actor()'::regprocedure,'EXECUTE')
 OR pg_catalog.has_function_privilege(r.oid,'tw_attachment_http_private.registered_session_matches(uuid,jsonb)'::regprocedure,'EXECUTE')))
 OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid='tw_attachment_http_private.registered_session_matches(uuid,jsonb)'::regprocedure AND NOT p.prosecdef AND p.proowner=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='postgres'))
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR pg_catalog.has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 THEN RAISE EXCEPTION 'Unexpected session bridge access';END IF;
END $install$;
