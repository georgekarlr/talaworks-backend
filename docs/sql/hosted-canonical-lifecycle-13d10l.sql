-- 13D10L: integrate inactive retained-capacity availability policy.
-- Exact existing guard signatures, ownership and ACLs preserved.
-- No operating-mode or budget seed, no cleanup flag or caller activation.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $preflight$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry,tw_identity.data_intake_gate,tw_identity.storage_retained_capacity_v2,tw_identity.storage_attempt_budget_v2,tw_identity.storage_destination_budget_v2,tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2 IN ACCESS EXCLUSIVE MODE;
 IF NOT ((SELECT count(*) FROM pg_auth_members a JOIN pg_roles r ON r.oid=a.roleid JOIN pg_roles m ON m.oid=a.member JOIN pg_roles gr ON gr.oid=a.grantor WHERE r.rolname='tw_attachment_http_owner' AND m.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=1 AND (SELECT count(*) FROM pg_auth_members a JOIN pg_roles r ON r.oid=a.roleid WHERE r.rolname='tw_attachment_http_owner')=1)
 OR EXISTS(SELECT 1 FROM pg_auth_members a WHERE a.member=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner'))
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE r.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',r.oid,'MEMBER'))
 OR EXISTS(SELECT 1 FROM tw_identity.storage_retained_capacity_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2)
 THEN RAISE EXCEPTION 'Requires inactive empty storage foundation';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid='tw_identity.storage_retained_capacity_ready_v2(uuid)'::regprocedure AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres}')
 THEN RAISE EXCEPTION 'Unexpected retained capacity predicate';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_attachment_http_private.bind_manifest(jsonb,boolean)') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner') AND p.prosecdef=false AND p.provolatile='v' AND p.proacl::text='{tw_attachment_http_owner=X/tw_attachment_http_owner}' AND p.prosrc=$oldguard0$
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
end $oldguard0$ AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard changed: bind_manifest';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_attachment_http_private.lifecycle_preflight(uuid[])') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner') AND p.prosecdef=true AND p.provolatile='v' AND p.proacl::text='{tw_attachment_http_owner=X/tw_attachment_http_owner,postgres=X/tw_attachment_http_owner}' AND p.prosrc=$oldguard1$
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
end $oldguard1$ AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard changed: lifecycle_preflight';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.destination_accepts_new_files(uuid)') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef=true AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres}' AND p.prosrc=$oldguard2$
 select tw_identity.runtime_destination_registered(p_destination) and exists(
 select 1 from tw_identity.attachment_destinations d cross join tw_identity.data_intake_gate g
 where d.id=p_destination and g.singleton and g.attachment_cleanup_enabled and g.file_lifecycle_enabled
 and ((d.mode='byos' and g.byos_cleanup_worker_enabled) or (d.mode='talaworks_managed' and g.managed_cleanup_worker_enabled)))
$oldguard2$ AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard changed: destination_accepts_new_files';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.require_file_lifecycle()') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef=true AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres}' AND p.prosrc=$oldguard3$
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled and file_lifecycle_enabled) then raise exception 'File intake unavailable' using errcode='42501';end if;
end $oldguard3$ AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard changed: require_file_lifecycle';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.require_multipart_ledger()') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef=true AND p.provolatile='v' AND p.proacl::text='{postgres=X/postgres,tw_attachment_http_owner=X/postgres}' AND p.prosrc=$oldguard4$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_sessions_enabled and multipart_cleanup_enabled and attachment_cleanup_enabled for share;
 if not found then raise exception 'Multipart unavailable' using errcode='42501';end if;
end $oldguard4$ AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard changed: require_multipart_ledger';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.require_staff_output_transfer()') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef=true AND p.provolatile='v' AND p.proacl::text='{postgres=X/postgres,tw_attachment_http_owner=X/postgres}' AND p.prosrc=$oldguard5$
begin
 perform tw_identity.require_staff_output_runtime();
 -- A cleanup worker must be available before admitting any new stored output.
 perform 1 from tw_identity.data_intake_gate where singleton and staff_output_transfers_enabled
 and staff_output_cleanup_worker_enabled and attachment_cleanup_enabled for share;
 if not found then raise exception 'Output transfer unavailable' using errcode='42501';end if;
end $oldguard5$ AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard changed: require_staff_output_transfer';END IF;
END $preflight$;

-- Pure destination availability reporting retains normal registration and
-- cleanup-supported alternatives. The actual canonical transfer context
-- retains its actor, manifest, revision, reservation and physical quota checks.
CREATE OR REPLACE FUNCTION tw_identity.destination_accepts_new_files(p_destination uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $newguard0$
 select tw_identity.runtime_destination_registered(p_destination) and exists(
 select 1 from tw_identity.attachment_destinations d cross join tw_identity.data_intake_gate g
 where d.id=p_destination and g.singleton and g.file_lifecycle_enabled
 and ((g.attachment_cleanup_enabled and ((d.mode='byos' and g.byos_cleanup_worker_enabled) or (d.mode='talaworks_managed' and g.managed_cleanup_worker_enabled))) or tw_identity.storage_retained_capacity_ready_v2(d.id)))
$newguard0$;

CREATE OR REPLACE FUNCTION tw_identity.require_file_lifecycle() RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $newguard1$
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled and (attachment_cleanup_enabled or (session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer' and tw_identity.storage_retained_capacity_ready_v2(NULL))) and file_lifecycle_enabled) then raise exception 'File intake unavailable' using errcode='42501';end if;
end $newguard1$;

CREATE OR REPLACE FUNCTION tw_identity.require_multipart_ledger() RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $newguard2$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_sessions_enabled and ((multipart_cleanup_enabled and attachment_cleanup_enabled) or (session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer' and tw_identity.storage_retained_capacity_ready_v2(NULL))) for share;
 if not found then raise exception 'Multipart unavailable' using errcode='42501';end if;
end $newguard2$;

CREATE OR REPLACE FUNCTION tw_identity.require_staff_output_transfer() RETURNS void LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $newguard3$
begin
 perform tw_identity.require_staff_output_runtime();
 -- A cleanup worker or explicit budget-backed retained mode is required.
 perform 1 from tw_identity.data_intake_gate where singleton and staff_output_transfers_enabled
 and ((staff_output_cleanup_worker_enabled and attachment_cleanup_enabled) or (session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer' and tw_identity.storage_retained_capacity_ready_v2(NULL))) for share;
 if not found then raise exception 'Output transfer unavailable' using errcode='42501';end if;
end $newguard3$;

-- Only the non-login private transfer owner needs this exact predicate.
GRANT EXECUTE ON FUNCTION tw_identity.storage_retained_capacity_ready_v2(uuid) TO tw_attachment_http_owner;
GRANT tw_attachment_http_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_owner;
SET LOCAL ROLE tw_attachment_http_owner;
CREATE OR REPLACE FUNCTION tw_attachment_http_private.bind_manifest(p_manifest jsonb, p_record_only boolean) RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $newguard0$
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
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and (attachment_cleanup_enabled or tw_identity.storage_retained_capacity_ready_v2(NULL))) then raise exception 'Runtime unavailable' using errcode='42501';end if;
  foreach d in array ids loop
   if tw_identity.runtime_destination_configured(d) is distinct from true
   or (tw_identity.storage_retained_capacity_ready_v2(NULL) and tw_identity.storage_retained_capacity_ready_v2(d) is distinct from true) then raise exception 'Runtime unavailable' using errcode='42501';end if;
  end loop;
 end if;
end $newguard0$;

CREATE OR REPLACE FUNCTION tw_attachment_http_private.lifecycle_preflight(p_destinations uuid[]) RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $newguard1$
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
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and (attachment_cleanup_enabled or tw_identity.storage_retained_capacity_ready_v2(NULL)) and file_lifecycle_enabled) then return false;end if;
 foreach d in array ids loop
  if tw_identity.runtime_destination_configured(d) is distinct from true
   or (tw_identity.storage_retained_capacity_ready_v2(NULL) and tw_identity.storage_retained_capacity_ready_v2(d) is distinct from true) then return false;end if;
 end loop;
 return true;
exception when invalid_text_representation or invalid_parameter_value then return false;
end $newguard1$;
RESET ROLE;
REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_owner;
REVOKE tw_attachment_http_owner FROM postgres GRANTED BY postgres RESTRICT;

-- Atomic installation invariants; no application invocation or post-install test.
DO $invariants$
BEGIN
 IF NOT ((SELECT count(*) FROM pg_auth_members a JOIN pg_roles r ON r.oid=a.roleid JOIN pg_roles m ON m.oid=a.member JOIN pg_roles gr ON gr.oid=a.grantor WHERE r.rolname='tw_attachment_http_owner' AND m.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=1 AND (SELECT count(*) FROM pg_auth_members a JOIN pg_roles r ON r.oid=a.roleid WHERE r.rolname='tw_attachment_http_owner')=1) OR has_schema_privilege('tw_attachment_http_owner','tw_attachment_http_private','CREATE')
 OR EXISTS(SELECT 1 FROM tw_identity.storage_retained_capacity_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) x WHERE p.oid='tw_identity.storage_retained_capacity_ready_v2(uuid)'::regprocedure AND (x.grantee NOT IN (p.proowner,(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner')) OR x.is_grantable))
 THEN RAISE EXCEPTION 'Retained capacity boundary must remain inactive';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_attachment_http_private.bind_manifest(jsonb,boolean)') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner') AND p.prosecdef=false AND p.provolatile='v' AND p.proacl::text='{tw_attachment_http_owner=X/tw_attachment_http_owner}' AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard ownership or ACL changed: bind_manifest';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_attachment_http_private.lifecycle_preflight(uuid[])') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner') AND p.prosecdef=true AND p.provolatile='v' AND p.proacl::text='{tw_attachment_http_owner=X/tw_attachment_http_owner,postgres=X/tw_attachment_http_owner}' AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard ownership or ACL changed: lifecycle_preflight';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.destination_accepts_new_files(uuid)') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef=true AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres}' AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard ownership or ACL changed: destination_accepts_new_files';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.require_file_lifecycle()') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef=true AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres}' AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard ownership or ACL changed: require_file_lifecycle';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.require_multipart_ledger()') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef=true AND p.provolatile='v' AND p.proacl::text='{postgres=X/postgres,tw_attachment_http_owner=X/postgres}' AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard ownership or ACL changed: require_multipart_ledger';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('tw_identity.require_staff_output_transfer()') AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef=true AND p.provolatile='v' AND p.proacl::text='{postgres=X/postgres,tw_attachment_http_owner=X/postgres}' AND coalesce('search_path=""'=ANY(p.proconfig),false)) THEN RAISE EXCEPTION 'Guard ownership or ACL changed: require_staff_output_transfer';END IF;
END $invariants$;
