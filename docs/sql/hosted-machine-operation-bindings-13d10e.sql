-- 13D10E: private transfer operation bindings, disabled foundation only.
-- No managed Auth grants, public RPC, external machine execution, cleanup
-- access, business writes, issuer activation, or storage gate changes.
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $install$
DECLARE owner_oid oid; function_spec record; relation_spec record; expected_column text;
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry IN ACCESS EXCLUSIVE MODE;
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid JOIN pg_catalog.pg_roles mm ON mm.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE rr.rolname IN ('tw_attachment_http_owner','tw_attachment_http_guard_owner') AND mm.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=2 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid WHERE rr.rolname IN ('tw_attachment_http_owner','tw_attachment_http_guard_owner'))=2) THEN RAISE EXCEPTION 'Unexpected installer membership';END IF;
 SELECT oid INTO STRICT owner_oid FROM pg_catalog.pg_roles WHERE rolname='tw_attachment_http_owner'
 AND NOT (rolcanlogin OR rolinherit OR rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls);
 IF EXISTS(SELECT 1 FROM pg_catalog.pg_auth_members WHERE member=owner_oid)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR pg_catalog.has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles rr WHERE rr.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_catalog.pg_has_role('authenticator',rr.oid,'MEMBER'))
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL pg_catalog.jsonb_each(pg_catalog.to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname IN ('tw_attachment_api_login','tw_attachment_cleanup_login') AND rolcanlogin)
 THEN RAISE EXCEPTION 'Foundation not inactive';END IF;
 IF EXISTS(SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
 WHERE (n.nspname='public' AND left(p.proname,19)='tw_attachment_http_')
 OR (n.nspname='tw_attachment_http_private' AND p.proname IN ('bind_manifest','bind_actor','require_reservation','require_output_reservation','lifecycle_preflight')))
 THEN RAISE EXCEPTION 'Operation function collision';END IF;
 IF EXISTS(SELECT 1 FROM (VALUES ('tw_identity.actor()'),('tw_identity.physical_binding_matches(uuid,text,text)'),('tw_identity.runtime_destination_configured(uuid)')) v(sig)
 LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(v.sig)
 WHERE p.oid IS NULL OR NOT p.prosecdef OR p.proowner<>(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='postgres'))
 THEN RAISE EXCEPTION 'Unexpected canonical dependency';END IF;
 FOR relation_spec IN SELECT * FROM (VALUES ('tw_attachment_http_private.registry',ARRAY['purpose','subject','enabled'],'http_owner_registry_read'),
 ('tw_identity.principals',ARRAY['id','state'],'http_owner_bound_principal_read'),
 ('tw_identity.attachment_reservations',ARRAY['id','submission_id','destination_id','object_id'],'http_owner_reservations_read'),
 ('tw_identity.data_intake_gate',ARRAY['singleton','enabled','processing_enabled','attachment_planning_enabled','attachment_reservations_enabled','attachment_transfers_enabled','attachment_cleanup_enabled','file_lifecycle_enabled'],'http_owner_gate_read'),
 ('tw_identity.approval_output_drafts',ARRAY['id','submission_id'],'http_owner_output_draft_read'),
 ('tw_identity.approval_output_reservations',ARRAY['id','draft_id','destination_id','attempt_id','object_id','released_at'],'http_owner_output_reservation_read')) v(relation_name,columns,policy_name) LOOP
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_class WHERE oid=pg_catalog.to_regclass(relation_spec.relation_name) AND relkind='r' AND relrowsecurity AND relowner=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='postgres'))
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_policy WHERE polrelid=pg_catalog.to_regclass(relation_spec.relation_name) AND polname=relation_spec.policy_name)
 THEN RAISE EXCEPTION 'Unexpected binding relation or policy';END IF;
 FOREACH expected_column IN ARRAY relation_spec.columns LOOP
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass(relation_spec.relation_name) AND attname=expected_column AND attnum>0 AND NOT attisdropped)
 THEN RAISE EXCEPTION 'Binding column absent';END IF;
 END LOOP;
 END LOOP;
 GRANT USAGE ON SCHEMA tw_attachment_http_private,tw_identity TO tw_attachment_http_owner;
 GRANT SELECT(purpose,subject,enabled) ON tw_attachment_http_private.registry TO tw_attachment_http_owner;
 CREATE POLICY http_owner_registry_read ON tw_attachment_http_private.registry FOR SELECT TO tw_attachment_http_owner USING (true);
 GRANT SELECT(id,state) ON tw_identity.principals TO tw_attachment_http_owner;
 CREATE POLICY http_owner_bound_principal_read ON tw_identity.principals FOR SELECT TO tw_attachment_http_owner USING (id::text = nullif(current_setting('request.jwt.claim.sub',true),''));
 GRANT SELECT(id,submission_id,destination_id,object_id) ON tw_identity.attachment_reservations TO tw_attachment_http_owner;
 CREATE POLICY http_owner_reservations_read ON tw_identity.attachment_reservations FOR SELECT TO tw_attachment_http_owner USING (exists(select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m where m->>'destinationId'=attachment_reservations.destination_id::text));
 GRANT SELECT(singleton,enabled,processing_enabled,attachment_planning_enabled,attachment_reservations_enabled,attachment_transfers_enabled,attachment_cleanup_enabled,file_lifecycle_enabled) ON tw_identity.data_intake_gate TO tw_attachment_http_owner;
 CREATE POLICY http_owner_gate_read ON tw_identity.data_intake_gate FOR SELECT TO tw_attachment_http_owner USING (singleton);
 GRANT SELECT(id,submission_id) ON tw_identity.approval_output_drafts TO tw_attachment_http_owner;
 CREATE POLICY http_owner_output_draft_read ON tw_identity.approval_output_drafts FOR SELECT TO tw_attachment_http_owner USING (exists(select 1 from tw_identity.approval_output_reservations r where r.draft_id=approval_output_drafts.id));
 GRANT SELECT(id,draft_id,destination_id,attempt_id,object_id,released_at) ON tw_identity.approval_output_reservations TO tw_attachment_http_owner;
 CREATE POLICY http_owner_output_reservation_read ON tw_identity.approval_output_reservations FOR SELECT TO tw_attachment_http_owner USING (exists(select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m where m->>'destinationId'=approval_output_reservations.destination_id::text));
 GRANT EXECUTE ON FUNCTION tw_identity.actor(),tw_identity.physical_binding_matches(uuid,text,text),tw_identity.runtime_destination_configured(uuid) TO tw_attachment_http_owner;
 create function tw_attachment_http_private.bind_manifest(p_manifest jsonb,p_record_only boolean) returns void
language plpgsql security invoker set search_path='' as $f$
declare item jsonb; ids uuid[]:='{}'; d uuid;
begin
 if current_user<>'tw_attachment_http_owner' or tw_attachment_http_private.machine_ok('transfer') is distinct from true
 or nullif(current_setting('tw.http_machine_claims',true),'')::jsonb is distinct from
 coalesce(nullif(current_setting('request.jwt.claim',true),''),nullif(current_setting('request.jwt.claims',true),''))::jsonb or p_record_only is null then raise exception 'Machine denied' using errcode='42501';end if;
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
language plpgsql security invoker volatile set search_path='' as $f$
declare c jsonb;
begin
 if current_user<>'tw_attachment_http_owner' or tw_attachment_http_private.machine_ok('transfer') is distinct from true
 or nullif(current_setting('tw.http_machine_claims',true),'')::jsonb is distinct from
 coalesce(nullif(current_setting('request.jwt.claim',true),''),nullif(current_setting('request.jwt.claims',true),''))::jsonb or p_actor is null or p_session is null
 or exists(select 1 from tw_attachment_http_private.registry where subject=p_actor)
 then raise exception 'Actor denied' using errcode='42501';end if;
 c:=jsonb_build_object('sub',p_actor,'session_id',p_session,'is_anonymous',false);
 -- Enclosing private wrappers MUST restore all three original settings.
 perform set_config('request.jwt.claim',c::text,true);
 perform set_config('request.jwt.claims',c::text,true);
 perform set_config('request.jwt.claim.sub',p_actor::text,true);
 if tw_identity.actor() is distinct from p_actor
 or not exists(select 1 from tw_identity.principals where id=p_actor and state='active')
 then raise exception 'Actor denied' using errcode='42501';end if;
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
language plpgsql volatile security definer set search_path='' as $f$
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
 REVOKE ALL ON FUNCTION tw_attachment_http_private.bind_manifest(jsonb,boolean),
 tw_attachment_http_private.bind_actor(uuid,uuid),
 tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid),
 tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid),
 tw_attachment_http_private.lifecycle_preflight(uuid[])
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
 -- Temporary installer SET, preserving platform creator memberships.
 GRANT tw_attachment_http_owner,tw_attachment_http_guard_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
 IF NOT pg_catalog.pg_has_role('postgres','tw_attachment_http_owner','SET') OR NOT pg_catalog.pg_has_role('postgres','tw_attachment_http_guard_owner','SET') THEN RAISE EXCEPTION 'Temporary installer SET unavailable';END IF;
 GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.bind_manifest(jsonb,boolean) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.bind_actor(uuid,uuid) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.lifecycle_preflight(uuid[]) OWNER TO tw_attachment_http_owner;
 REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_owner;
 SET LOCAL ROLE tw_attachment_http_guard_owner;
 GRANT EXECUTE ON FUNCTION tw_attachment_http_private.machine_ok(text),tw_attachment_http_private.machine_claims_ok(text,jsonb) TO tw_attachment_http_owner;
 RESET ROLE;
 REVOKE tw_attachment_http_owner,tw_attachment_http_guard_owner FROM postgres GRANTED BY postgres RESTRICT;
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid JOIN pg_catalog.pg_roles mm ON mm.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE rr.rolname IN ('tw_attachment_http_owner','tw_attachment_http_guard_owner') AND mm.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=2 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid WHERE rr.rolname IN ('tw_attachment_http_owner','tw_attachment_http_guard_owner'))=2) THEN RAISE EXCEPTION 'Installer membership not restored';END IF;
 -- Atomic installation invariants, not application-function tests.
 FOR function_spec IN SELECT p.oid,p.proowner,p.prosecdef,p.proconfig,v.definer FROM (VALUES ('tw_attachment_http_private.bind_manifest(jsonb,boolean)',false),
 ('tw_attachment_http_private.bind_actor(uuid,uuid)',false),
 ('tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid)',false),
 ('tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid)',false),
 ('tw_attachment_http_private.lifecycle_preflight(uuid[])',true)) v(sig,definer)
 LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(v.sig)
 LOOP
 IF function_spec.oid IS NULL OR function_spec.proowner IS DISTINCT FROM owner_oid OR function_spec.prosecdef IS DISTINCT FROM function_spec.definer
 OR coalesce('search_path=""'=ANY(function_spec.proconfig),false) IS NOT TRUE
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_proc p CROSS JOIN LATERAL pg_catalog.aclexplode(coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))) a WHERE p.oid=function_spec.oid AND a.grantee<>owner_oid)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles x WHERE x.rolname IN ('anon','authenticated','service_role','authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner') AND pg_catalog.has_function_privilege(x.oid,function_spec.oid,'EXECUTE'))
 THEN RAISE EXCEPTION 'Unexpected binding function permissions';END IF;
 END LOOP;
 IF pg_catalog.has_database_privilege(owner_oid,current_database(),'CREATE') OR EXISTS(SELECT 1 FROM pg_catalog.pg_namespace n WHERE n.nspname IN ('public','auth','tw_identity','tw_attachment_http_private') AND pg_catalog.has_schema_privilege(owner_oid,n.oid,'CREATE,USAGE WITH GRANT OPTION'))
 THEN RAISE EXCEPTION 'Unexpected operation owner creation or delegation privilege';END IF;
 IF EXISTS(SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('auth','tw_identity','tw_attachment_http_private') AND c.relkind IN ('r','p','v','m','f') AND (c.relowner=owner_oid OR pg_catalog.has_table_privilege(owner_oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR pg_catalog.has_any_column_privilege(owner_oid,c.oid,'INSERT,UPDATE,REFERENCES,SELECT WITH GRANT OPTION')))
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='auth' AND c.relkind IN ('r','p','v','m','f') AND pg_catalog.has_any_column_privilege(owner_oid,c.oid,'SELECT'))
 THEN RAISE EXCEPTION 'Unexpected broad operation owner table access';END IF;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR pg_catalog.has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 THEN RAISE EXCEPTION 'Machine foundation not inactive';END IF;
END $install$;
