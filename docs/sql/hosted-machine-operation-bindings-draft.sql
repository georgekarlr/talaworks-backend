-- 13D7O: INACTIVE OPERATION BINDINGS REVIEW DRAFT. NEVER APPLY AS-IS.
-- No public wrappers, canonical replacements, mutation grants or caller membership.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $review$ BEGIN
 RAISE EXCEPTION '13D7O review draft: not authorized for execution';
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
-- Fixed source-derived direct read contract; multipart access deferred.
CREATE TEMP TABLE binding_expected(relation_name text PRIMARY KEY, columns text[] NOT NULL, policy_name text NOT NULL) ON COMMIT DROP;
INSERT INTO binding_expected VALUES
 ('tw_attachment_http_private.registry',ARRAY['purpose','subject','enabled'],'http_owner_registry_read'),
 ('auth.users',ARRAY['id','email','email_confirmed_at','is_anonymous','banned_until','deleted_at'],'http_owner_users_read'),
 ('auth.sessions',ARRAY['id','user_id','created_at','not_after'],'http_owner_sessions_read'),
 ('tw_identity.principals',ARRAY['id','state'],'http_owner_principals_read'),
 ('tw_identity.attachment_reservations',ARRAY['id','submission_id','destination_id','object_id'],'http_owner_reservations_read'),
 ('tw_identity.data_intake_gate',ARRAY['singleton','enabled','processing_enabled','attachment_planning_enabled','attachment_reservations_enabled','attachment_transfers_enabled','attachment_cleanup_enabled','file_lifecycle_enabled'],'http_owner_gate_read'),
 ('tw_identity.approval_output_drafts',ARRAY['id','submission_id'],'http_owner_output_draft_read'),
 ('tw_identity.approval_output_reservations',ARRAY['id','draft_id','destination_id','attempt_id','object_id','released_at'],'http_owner_output_reservation_read');
DO $preconditions$
DECLARE r record; o oid; x oid; name text;
BEGIN
 IF (SELECT count(*) FROM pg_roles WHERE rolname IN ('tw_attachment_http_owner','tw_attachment_http_cleanup_owner'))<>2
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('tw_attachment_http_owner','tw_attachment_http_cleanup_owner')
   AND (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls))
 THEN RAISE EXCEPTION 'Unexpected operation owner attributes'; END IF;
 FOR o IN SELECT oid FROM pg_roles WHERE rolname IN ('tw_attachment_http_owner','tw_attachment_http_cleanup_owner') LOOP
  IF EXISTS(SELECT 1 FROM pg_auth_members WHERE member=o OR (roleid=o AND member<>(SELECT oid FROM pg_roles WHERE rolname=current_user)))
  THEN RAISE EXCEPTION 'Unexpected operation owner membership'; END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE (n.nspname='public' AND left(p.proname,19)='tw_attachment_http_')
   OR (n.nspname='tw_attachment_http_private' AND p.proname IN ('bind_manifest','bind_actor','require_reservation','require_output_reservation','lifecycle_preflight')))
 THEN RAISE EXCEPTION 'Binding or RPC already exists'; END IF;
 FOR r IN SELECT * FROM binding_expected LOOP
  x:=to_regclass(r.relation_name);
  IF x IS NULL OR NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=x AND relkind IN ('r','p') AND relrowsecurity)
   OR EXISTS(SELECT 1 FROM pg_policy WHERE polrelid=x AND polname=r.policy_name)
  THEN RAISE EXCEPTION 'Missing relation RLS or policy collision'; END IF;
  FOREACH name IN ARRAY r.columns LOOP
   IF NOT EXISTS(SELECT 1 FROM pg_attribute WHERE attrelid=x AND attname=name AND attnum>0 AND NOT attisdropped)
   THEN RAISE EXCEPTION 'Missing expected binding column'; END IF;
  END LOOP;
 END LOOP;
 IF to_regprocedure('tw_identity.actor()') IS NULL
 OR to_regprocedure('tw_identity.physical_binding_matches(uuid,text,text)') IS NULL
 OR to_regprocedure('tw_identity.runtime_destination_configured(uuid)') IS NULL
 THEN RAISE EXCEPTION 'Missing canonical binding dependency'; END IF;
END $preconditions$;
GRANT USAGE ON SCHEMA tw_attachment_http_private,tw_identity,auth TO tw_attachment_http_owner;
GRANT USAGE ON SCHEMA tw_attachment_http_private,tw_identity TO tw_attachment_http_cleanup_owner;
GRANT SELECT(purpose,subject,enabled) ON tw_attachment_http_private.registry TO tw_attachment_http_owner;
CREATE POLICY http_owner_registry_read ON tw_attachment_http_private.registry FOR SELECT TO tw_attachment_http_owner USING (true);
GRANT SELECT(id,email,email_confirmed_at,is_anonymous,banned_until,deleted_at) ON auth.users TO tw_attachment_http_owner;
CREATE POLICY http_owner_users_read ON auth.users FOR SELECT TO tw_attachment_http_owner USING (true);
GRANT SELECT(id,user_id,created_at,not_after) ON auth.sessions TO tw_attachment_http_owner;
CREATE POLICY http_owner_sessions_read ON auth.sessions FOR SELECT TO tw_attachment_http_owner USING (true);
GRANT SELECT(id,state) ON tw_identity.principals TO tw_attachment_http_owner;
CREATE POLICY http_owner_principals_read ON tw_identity.principals FOR SELECT TO tw_attachment_http_owner USING (true);
GRANT SELECT(id,submission_id,destination_id,object_id) ON tw_identity.attachment_reservations TO tw_attachment_http_owner;
CREATE POLICY http_owner_reservations_read ON tw_identity.attachment_reservations FOR SELECT TO tw_attachment_http_owner USING (true);
GRANT SELECT(singleton,enabled,processing_enabled,attachment_planning_enabled,attachment_reservations_enabled,attachment_transfers_enabled,attachment_cleanup_enabled,file_lifecycle_enabled) ON tw_identity.data_intake_gate TO tw_attachment_http_owner;
CREATE POLICY http_owner_gate_read ON tw_identity.data_intake_gate FOR SELECT TO tw_attachment_http_owner USING (true);
GRANT SELECT(id,submission_id) ON tw_identity.approval_output_drafts TO tw_attachment_http_owner;
CREATE POLICY http_owner_output_draft_read ON tw_identity.approval_output_drafts FOR SELECT TO tw_attachment_http_owner USING (true);
GRANT SELECT(id,draft_id,destination_id,attempt_id,object_id,released_at) ON tw_identity.approval_output_reservations TO tw_attachment_http_owner;
CREATE POLICY http_owner_output_reservation_read ON tw_identity.approval_output_reservations FOR SELECT TO tw_attachment_http_owner USING (true);
-- Exact non-mutating direct canonical dependencies. Existing ACL deltas must
-- be reviewed privately; these grants are not full transitive safety proof.
GRANT EXECUTE ON FUNCTION tw_identity.actor(),tw_identity.physical_binding_matches(uuid,text,text),tw_identity.runtime_destination_configured(uuid) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_attachment_http_private.machine_ok(text),tw_attachment_http_private.machine_claims_ok(text,jsonb) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_attachment_http_private.machine_ok(text) TO tw_attachment_http_cleanup_owner;

-- Helpers are internal. Future fixed wrappers must authenticate the original
-- machine before binding actor/manifest, restore all transaction-local context,
-- and never permit caller-supplied context to authorize the machine itself.
create function tw_attachment_http_private.bind_manifest(p_manifest jsonb,p_record_only boolean) returns void
language plpgsql security invoker set search_path='' as $f$
declare item jsonb; ids uuid[]:='{}'; d uuid;
begin
 perform set_config('tw.runtime_destinations','[]',true);
 if p_manifest is null or jsonb_typeof(p_manifest)<>'array' then raise exception 'Manifest denied' using errcode='42501';end if;
 if jsonb_array_length(p_manifest) not between 1 and 32 then raise exception 'Manifest denied' using errcode='42501';end if;
 for item in select value from jsonb_array_elements(p_manifest) loop
  if jsonb_typeof(item)<>'object' then raise exception 'Manifest denied' using errcode='42501';end if;
  if (select array_agg(k order by k) from jsonb_object_keys(item) k) is distinct from array['destinationId','fingerprint','mode'] or
  jsonb_typeof(item->'destinationId') is distinct from 'string' or (item->>'destinationId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
  (item->>'mode' in ('talaworks_managed','byos')) is not true or jsonb_typeof(item->'fingerprint') is distinct from 'string' or (item->>'fingerprint') !~ '^[a-f0-9]{64}$' then raise exception 'Manifest denied' using errcode='42501';end if;
  d:=(item->>'destinationId')::uuid;
  if d=any(ids) or tw_identity.physical_binding_matches(d,item->>'mode',item->>'fingerprint') is distinct from true then raise exception 'Manifest denied' using errcode='42501';end if;
  ids:=array_append(ids,d);
 end loop;
 perform set_config('tw.runtime_destinations',p_manifest::text,true);
 if not p_record_only then
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled) then raise exception 'Runtime unavailable' using errcode='42501';end if;
  foreach d in array ids loop
   if tw_identity.runtime_destination_configured(d) is distinct from true then raise exception 'Runtime unavailable' using errcode='42501';end if;
  end loop;
 end if;
end $f$;

create function tw_attachment_http_private.bind_actor(p_actor uuid,p_session uuid) returns void
language plpgsql security invoker set search_path='' as $f$
begin
 if p_actor is null or p_session is null or exists(select 1 from tw_attachment_http_private.registry where subject=p_actor) or not exists(select 1 from tw_identity.principals where id=p_actor and state='active') or not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id where u.id=p_actor and s.id=p_session and u.deleted_at is null and u.email is not null and u.email_confirmed_at is not null and not u.is_anonymous and (u.banned_until is null or u.banned_until<statement_timestamp()) and s.created_at is not null and (s.not_after is null or s.not_after>statement_timestamp())) then raise exception 'Actor denied' using errcode='42501';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',p_actor,'session_id',p_session,'is_anonymous',false)::text,true);
 perform set_config('request.jwt.claim.sub',p_actor::text,true);
 if tw_identity.actor() is distinct from p_actor then raise exception 'Actor denied' using errcode='42501';end if;
end $f$;

create function tw_attachment_http_private.require_reservation(p_submission uuid,p_destination uuid,p_res uuid,p_object uuid) returns void
language plpgsql security invoker set search_path='' as $f$
begin
 if not exists(select 1 from tw_identity.attachment_reservations where id=p_res and submission_id=p_submission and destination_id=p_destination and object_id=p_object) or
 not exists(select 1 from jsonb_array_elements(current_setting('tw.runtime_destinations',true)::jsonb) m where m->>'destinationId'=p_destination::text) then raise exception 'Reservation denied' using errcode='42501';end if;
end $f$;

create function tw_attachment_http_private.require_output_reservation(p_submission uuid,p_draft uuid,p_destination uuid,p_res uuid,p_attempt uuid,p_object uuid) returns void
language plpgsql security invoker set search_path='' as $f$
begin
 if not exists(select 1 from tw_identity.approval_output_reservations r join tw_identity.approval_output_drafts d on d.id=r.draft_id where r.id=p_res and d.id=p_draft and d.submission_id=p_submission and r.destination_id=p_destination and r.attempt_id=p_attempt and r.object_id=p_object and r.released_at is null)
 or not exists(select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m where m->>'destinationId'=p_destination::text) then
  raise exception 'Output reservation denied' using errcode='42501';
 end if;
end $f$;

create function tw_attachment_http_private.lifecycle_preflight(p_destinations uuid[]) returns boolean
language plpgsql stable security definer set search_path='' as $f$
declare c jsonb; m jsonb; ids uuid[]; d uuid;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'tw_attachment_http_transfer' then return false;end if;
 c:=nullif(current_setting('tw.http_machine_claims',true),'')::jsonb;
 if c is null or tw_attachment_http_private.machine_claims_ok('transfer',c) is distinct from true then return false;end if;
 if p_destinations is null or cardinality(p_destinations) not between 1 and 32 or array_position(p_destinations,null) is not null or cardinality(p_destinations)<>(select count(distinct x) from unnest(p_destinations) x) then return false;end if;
 m:=nullif(current_setting('tw.runtime_destinations',true),'')::jsonb;
 if jsonb_typeof(m) is distinct from 'array' or jsonb_array_length(m)<>cardinality(p_destinations) then return false;end if;
 select array_agg((x->>'destinationId')::uuid order by (x->>'destinationId')::uuid) into ids from jsonb_array_elements(m) x;
 if ids is distinct from (select array_agg(x order by x) from unnest(p_destinations) x) then return false;end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled and file_lifecycle_enabled) then return false;end if;
 foreach d in array ids loop
  if tw_identity.runtime_destination_configured(d) is distinct from true then return false;end if;
 end loop;
 return true;
exception when invalid_text_representation or invalid_parameter_value then return false;
end $f$;

GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.bind_manifest(jsonb,boolean) OWNER TO tw_attachment_http_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.bind_manifest(jsonb,boolean) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
ALTER FUNCTION tw_attachment_http_private.bind_actor(uuid,uuid) OWNER TO tw_attachment_http_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.bind_actor(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
ALTER FUNCTION tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid) OWNER TO tw_attachment_http_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
ALTER FUNCTION tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid) OWNER TO tw_attachment_http_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
ALTER FUNCTION tw_attachment_http_private.lifecycle_preflight(uuid[]) OWNER TO tw_attachment_http_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.lifecycle_preflight(uuid[]) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_owner;

-- Bounded catalog assertions only; do not invoke application functions.
DO $verify_bindings$
DECLARE o oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner');
 k oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_cleanup_owner');
 f oid; expected_definer boolean; t record; a record; p record; expected boolean; role_id oid;
BEGIN
 FOR f,expected_definer IN SELECT to_regprocedure(v.signature)::oid,v.definer FROM (VALUES
 ('tw_attachment_http_private.bind_manifest(jsonb,boolean)',false),
 ('tw_attachment_http_private.bind_actor(uuid,uuid)',false),
 ('tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid)',false),
 ('tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid)',false),
 ('tw_attachment_http_private.lifecycle_preflight(uuid[])',true)
 ) v(signature,definer) LOOP
  IF f IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc WHERE oid=f AND proowner=o
   AND prosecdef=expected_definer AND coalesce('search_path=""'=ANY(proconfig),false))
  OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f AND a.grantee<>o)
  THEN RAISE EXCEPTION 'Unexpected binding function security or ACL'; END IF;
 END LOOP;
 FOR role_id IN SELECT unnest(ARRAY[o,k]) LOOP
  IF has_database_privilege(role_id,current_database(),'CREATE') OR EXISTS(
   SELECT 1 FROM pg_namespace WHERE nspname IN ('public','auth','tw_identity','tw_attachment_http_private')
   AND has_schema_privilege(role_id,oid,'CREATE,USAGE WITH GRANT OPTION'))
  THEN RAISE EXCEPTION 'Unexpected owner creation or delegation privilege'; END IF;
  FOR t IN SELECT c.oid,c.relkind,c.relowner FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
   WHERE n.nspname IN ('auth','tw_identity','tw_attachment_http_private') AND c.relkind IN ('r','p','v','m','f','S') LOOP
   IF t.relowner=role_id THEN RAISE EXCEPTION 'Unexpected owner relation ownership'; END IF;
   IF t.relkind='S' THEN
    IF has_sequence_privilege(role_id,t.oid,'USAGE,SELECT,UPDATE') THEN RAISE EXCEPTION 'Unexpected sequence privilege'; END IF;
    CONTINUE;
   END IF;
   IF has_table_privilege(role_id,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN RAISE EXCEPTION 'Unexpected table-level privilege'; END IF;
   FOR a IN SELECT attnum,attname FROM pg_attribute WHERE attrelid=t.oid AND attnum>0 AND NOT attisdropped LOOP
    expected:=role_id=o AND EXISTS(SELECT 1 FROM binding_expected e WHERE to_regclass(e.relation_name)=t.oid AND a.attname=ANY(e.columns));
    IF has_column_privilege(role_id,t.oid,a.attnum,'SELECT') IS DISTINCT FROM expected
     OR has_column_privilege(role_id,t.oid,a.attnum,'INSERT,UPDATE,REFERENCES,SELECT WITH GRANT OPTION')
    THEN RAISE EXCEPTION 'Unexpected column privilege'; END IF;
   END LOOP;
   FOR p IN SELECT * FROM pg_policy WHERE polrelid=t.oid LOOP
    IF EXISTS(SELECT 1 FROM unnest(p.polroles) target WHERE CASE WHEN target=0 THEN true ELSE pg_has_role(role_id,target,'MEMBER') END)
    AND NOT (role_id=o AND EXISTS(SELECT 1 FROM binding_expected e WHERE to_regclass(e.relation_name)=t.oid AND e.policy_name=p.polname))
    THEN RAISE EXCEPTION 'Unexpected applicable policy'; END IF;
   END LOOP;
  END LOOP;
 END LOOP;
 IF EXISTS(SELECT 1 FROM binding_expected e WHERE NOT EXISTS(
  SELECT 1 FROM pg_policy p WHERE p.polrelid=to_regclass(e.relation_name) AND p.polname=e.policy_name
  AND p.polcmd='r' AND p.polpermissive AND p.polroles=ARRAY[o] AND pg_get_expr(p.polqual,p.polrelid)='true' AND p.polwithcheck IS NULL))
 THEN RAISE EXCEPTION 'Missing exact binding read policy'; END IF;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',oid,'MEMBER'))
 THEN RAISE EXCEPTION 'Binding phase must remain inactive'; END IF;
END $verify_bindings$;
ROLLBACK;
