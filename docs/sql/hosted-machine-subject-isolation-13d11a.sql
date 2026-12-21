-- 13D11A: isolate future machine subjects from ordinary TalaWorks identities.
-- No user creation, credentials, hook registration, issuance, caller grants,
-- registry subjects, capacity seed, feature flags or provider access.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $preflight$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry,tw_identity.principals,tw_identity.data_intake_gate IN SHARE ROW EXCLUSIVE MODE;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_retained_capacity_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE r.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',r.oid,'MEMBER'))
 OR has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR has_function_privilege('supabase_auth_admin','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'Requires disabled identity foundation';END IF;
 IF EXISTS(SELECT 1 FROM (VALUES ('tw_identity.principals'),('tw_attachment_http_private.registry')) v(rel) LEFT JOIN pg_class c ON c.oid=to_regclass(v.rel)
 WHERE c.oid IS NULL OR c.relowner<>(SELECT oid FROM pg_roles WHERE rolname='postgres') OR NOT c.relrowsecurity OR c.relacl::text<>'{postgres=arwdDxtm/postgres}')
 OR EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid IN ('tw_identity.principals'::regclass,'tw_attachment_http_private.registry'::regclass) AND NOT tgisinternal)
 THEN RAISE EXCEPTION 'Identity relation baseline changed';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.actor()') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres,tw_attachment_http_guard_owner=X/postgres,tw_attachment_http_hook_owner=X/postgres,tw_attachment_http_owner=X/postgres,tw_attachment_http_cleanup_owner=X/postgres}' AND p.prosrc=$prior0$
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
$prior0$ AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Canonical identity function changed';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.bootstrap()') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef AND p.provolatile='v' AND p.proacl::text='{postgres=X/postgres,authenticated=X/postgres}' AND p.prosrc=$prior1$
declare a uuid:=tw_identity.actor(); u auth.users%rowtype; p tw_identity.principals%rowtype; i tw_identity.identities%rowtype; sess auth.sessions%rowtype;
begin
 select * into strict u from auth.users where id=a;
 select * into strict sess from auth.sessions where user_id=a and id::text=auth.jwt()->>'session_id';
 insert into tw_identity.principals(id) values(a) on conflict(id) do nothing;
 select * into strict p from tw_identity.principals where id=a;
 if p.state<>'active' then raise exception 'Account unavailable' using errcode='42501'; end if;
 insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
 values(a,'talaworks://auth',a::text,'native_tala',u.email_confirmed_at) on conflict(issuer,subject) do nothing;
 select * into strict i from tw_identity.identities where issuer='talaworks://auth' and subject=a::text and principal_id=a and status='active';
 return jsonb_build_object(
  'principal',jsonb_build_object('principalId',a,'displayName',u.email,'primaryEmail',u.email,'accountState',p.state,'createdAt',p.created_at),
  'session',jsonb_build_object('sessionId',sess.id,'principalId',a,'activeIdentityId',i.id,'authMethod','native_tala','providerIssuer','talaworks://auth','authenticatedAt',sess.created_at),
  'identities',jsonb_build_array(jsonb_build_object('identityId',i.id,'principalId',a,'providerKind',i.kind,'issuer',i.issuer,'subject',i.subject,'emailHint',u.email,'displayLabel','TalaWorks Authentication','verifiedAt',i.verified_at,'status',i.status)),
  'auditEntries','[]'::jsonb);
end $prior1$ AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Canonical identity function changed';END IF;
END $preflight$;

-- Existing canonical privileged validator remains the single live Auth
-- account/session check. Registered subjects are excluded from ordinary
-- sessions, including stale ordinary JWTs minted before hook registration.
CREATE OR REPLACE FUNCTION tw_identity.actor() RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $actor$
declare a uuid:=auth.uid();
begin
 if a is null or coalesce((auth.jwt()->>'is_anonymous')::boolean,false)
 or not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id
   where u.id=a and u.deleted_at is null and u.email_confirmed_at is not null and u.email is not null and not u.is_anonymous
   and (u.banned_until is null or u.banned_until<now())
   and s.created_at is not null and s.id::text=auth.jwt()->>'session_id' and (s.not_after is null or s.not_after>now()))
 -- A registered subject must never be accepted as an ordinary application
 -- actor. The existing private machine session helper is the only intended
 -- machine-context caller; its independent machine checks remain required.
 or (exists(select 1 from tw_attachment_http_private.registry m where m.subject=a)
     and not exists(select 1 from tw_attachment_http_private.registry m
      where m.subject=a and m.enabled is true
       and auth.jwt()->>'sub'=a::text
       and auth.jwt()->>'iss'='https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'
       and auth.jwt()->'aud'='"authenticated"'::jsonb
       and auth.jwt()->'is_anonymous'='false'::jsonb
       and ((session_user='authenticator' and current_setting('role',true)='tw_attachment_http_'||m.purpose
             and auth.jwt()->>'role'='tw_attachment_http_'||m.purpose)
          or ((session_user='supabase_auth_admin' or current_setting('role',true)='supabase_auth_admin')
             and auth.jwt()->>'role'='authenticated'))))
 or exists(select 1 from tw_identity.principals p where p.id=a and p.state<>'active')
 then raise exception 'Verified session required' using errcode='42501'; end if;
 return a;
end
$actor$;
CREATE OR REPLACE FUNCTION tw_identity.bootstrap() RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $bootstrap$
declare a uuid:=tw_identity.actor(); u auth.users%rowtype; p tw_identity.principals%rowtype; i tw_identity.identities%rowtype; sess auth.sessions%rowtype;
begin
 if exists(select 1 from tw_attachment_http_private.registry where subject=a)
 then raise exception 'Account unavailable' using errcode='42501';end if;
 select * into strict u from auth.users where id=a;
 select * into strict sess from auth.sessions where user_id=a and id::text=auth.jwt()->>'session_id';
 insert into tw_identity.principals(id) values(a) on conflict(id) do nothing;
 select * into strict p from tw_identity.principals where id=a;
 if p.state<>'active' then raise exception 'Account unavailable' using errcode='42501'; end if;
 insert into tw_identity.identities(principal_id,issuer,subject,kind,verified_at)
 values(a,'talaworks://auth',a::text,'native_tala',u.email_confirmed_at) on conflict(issuer,subject) do nothing;
 select * into strict i from tw_identity.identities where issuer='talaworks://auth' and subject=a::text and principal_id=a and status='active';
 return jsonb_build_object(
  'principal',jsonb_build_object('principalId',a,'displayName',u.email,'primaryEmail',u.email,'accountState',p.state,'createdAt',p.created_at),
  'session',jsonb_build_object('sessionId',sess.id,'principalId',a,'activeIdentityId',i.id,'authMethod','native_tala','providerIssuer','talaworks://auth','authenticatedAt',sess.created_at),
  'identities',jsonb_build_array(jsonb_build_object('identityId',i.id,'principalId',a,'providerKind',i.kind,'issuer',i.issuer,'subject',i.subject,'emailHint',u.email,'displayLabel','TalaWorks Authentication','verifiedAt',i.verified_at,'status',i.status)),
  'auditEntries','[]'::jsonb);
end $bootstrap$;

-- Registry tombstones never become human identities. Registration requires
-- the existing administrative installer; only disabled subjects can be
-- inserted. Later activation must deliberately replace this interlock.
CREATE FUNCTION tw_attachment_http_private.registry_subject_fence_v2() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $registry$
BEGIN
 IF current_user<>'postgres' OR tg_table_schema<>'tw_attachment_http_private' OR tg_table_name<>'registry' THEN RAISE EXCEPTION 'Machine registry denied' USING errcode='42501';END IF;
 IF tg_op IN ('DELETE','TRUNCATE') THEN RAISE EXCEPTION 'Machine subject history retained' USING errcode='40001';END IF;
 IF new.enabled IS DISTINCT FROM false THEN RAISE EXCEPTION 'Machine activation unavailable' USING errcode='42501';END IF;
 IF tg_op='UPDATE' THEN
  IF (new.subject,new.purpose) IS DISTINCT FROM (old.subject,old.purpose) THEN RAISE EXCEPTION 'Machine identity immutable' USING errcode='40001';END IF;
 ELSIF tg_op='INSERT' THEN
  -- Provisioning must serialize with ordinary principal insertion.
  IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'Registration requires read committed';END IF;
  LOCK TABLE tw_identity.principals IN SHARE ROW EXCLUSIVE MODE;
  IF EXISTS(SELECT 1 FROM tw_identity.principals WHERE id=new.subject) THEN RAISE EXCEPTION 'Subject already an application principal' USING errcode='42501';END IF;
 ELSE RAISE EXCEPTION 'Registry operation denied' USING errcode='42501';END IF;
 RETURN new;
END $registry$;
REVOKE ALL ON FUNCTION tw_attachment_http_private.registry_subject_fence_v2() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_api_login,tw_attachment_cleanup_login,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER registry_subject_immutable_v2 BEFORE INSERT OR UPDATE OR DELETE ON tw_attachment_http_private.registry FOR EACH ROW EXECUTE FUNCTION tw_attachment_http_private.registry_subject_fence_v2();
CREATE TRIGGER registry_subject_no_truncate_v2 BEFORE TRUNCATE ON tw_attachment_http_private.registry FOR EACH STATEMENT EXECUTE FUNCTION tw_attachment_http_private.registry_subject_fence_v2();

-- Canonical principals are currently inserted through the existing
-- postgres-owned bootstrap. No new privileged function or table grant.
CREATE FUNCTION tw_identity.principal_machine_exclusion_v2() RETURNS trigger
 LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $principal$
BEGIN
 IF tg_table_schema<>'tw_identity' OR tg_table_name<>'principals' OR current_user<>'postgres' THEN RAISE EXCEPTION 'Principal insertion denied' USING errcode='42501';END IF;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE subject=new.id) THEN RAISE EXCEPTION 'Machine subject cannot be an application principal' USING errcode='42501';END IF;
 RETURN new;
END $principal$;
REVOKE ALL ON FUNCTION tw_identity.principal_machine_exclusion_v2() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_api_login,tw_attachment_cleanup_login,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER principal_machine_exclusion_v2 BEFORE INSERT OR UPDATE OF id ON tw_identity.principals FOR EACH ROW EXECUTE FUNCTION tw_identity.principal_machine_exclusion_v2();

DO $invariants$
BEGIN
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR has_function_privilege('supabase_auth_admin','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE')
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE r.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',r.oid,'MEMBER'))
 THEN RAISE EXCEPTION 'Identity boundary must stay disabled';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.actor()') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres,tw_attachment_http_guard_owner=X/postgres,tw_attachment_http_hook_owner=X/postgres,tw_attachment_http_owner=X/postgres,tw_attachment_http_cleanup_owner=X/postgres}' AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Identity validator permission changed';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.bootstrap()') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef AND p.provolatile='v' AND p.proacl::text='{postgres=X/postgres,authenticated=X/postgres}' AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Identity validator permission changed';END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid IN ('tw_identity.principal_machine_exclusion_v2()'::regprocedure,'tw_attachment_http_private.registry_subject_fence_v2()'::regprocedure) AND a.grantee<>p.proowner)
 THEN RAISE EXCEPTION 'Unexpected trigger permission';END IF;
END $invariants$;
