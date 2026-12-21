-- 13D7Q: INACTIVE CANONICAL AUTHORIZATION ADAPTER REVIEW DRAFT.
-- NEVER APPLY AS-IS. No live definition fetched or changed in this increment.
-- Repository baseline is exact source text, not evidence of deployed parity.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $review$ BEGIN
 RAISE EXCEPTION '13D7Q review draft: not authorized for execution';
END $review$;
DO $installer$ BEGIN
 IF current_user<>session_user THEN RAISE EXCEPTION 'Installer identity not pinned'; END IF;
END $installer$;
LOCK TABLE tw_attachment_http_private.registry IN ACCESS EXCLUSIVE MODE;
CREATE TEMP TABLE adapter_expected(
 signature text PRIMARY KEY, arguments text NOT NULL, result_type text NOT NULL,
 volatility text NOT NULL, prior_body text NOT NULL, next_body text NOT NULL
) ON COMMIT DROP;
INSERT INTO adapter_expected VALUES
 ('tw_identity.attachment_runtime_preflight(uuid[])','p_destinations uuid[]','boolean','s',$prior0$
declare login_name text:=session_user; ok boolean;
begin
 if login_name<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then return false;end if;
 if p_destinations is null or cardinality(p_destinations) not between 1 and 32 or array_position(p_destinations,null) is not null or cardinality(p_destinations)<>(select count(distinct x) from unnest(p_destinations) x) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit)) then return false;end if;
 if not pg_catalog.pg_has_role(login_name,'tw_attachment_service','MEMBER') or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_service') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER')) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then return false;end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then return false;end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled) then return false;end if;
 select count(*)=cardinality(p_destinations) into ok from tw_identity.attachment_destinations where id=any(p_destinations) and tw_identity.runtime_destination_configured(id);
 return coalesce(ok,false);
end $prior0$,$next0$
declare login_name text:=session_user; ok boolean;
begin
 -- HTTP-only candidate branch; legacy login/TLS checks below unchanged.
 if login_name='authenticator' and current_setting('role',true)='tw_attachment_http_transfer' then
  return tw_attachment_http_private.lifecycle_preflight(p_destinations);
 end if;
 if login_name<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then return false;end if;
 if p_destinations is null or cardinality(p_destinations) not between 1 and 32 or array_position(p_destinations,null) is not null or cardinality(p_destinations)<>(select count(distinct x) from unnest(p_destinations) x) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit)) then return false;end if;
 if not pg_catalog.pg_has_role(login_name,'tw_attachment_service','MEMBER') or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_service') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER')) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then return false;end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then return false;end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled) then return false;end if;
 select count(*)=cardinality(p_destinations) into ok from tw_identity.attachment_destinations where id=any(p_destinations) and tw_identity.runtime_destination_configured(id);
 return coalesce(ok,false);
end $next0$),
 ('tw_identity.require_bound_storage_cleanup(uuid,text,text)','p_destination uuid,p_fingerprint text,p_mode text','void','v',$prior1$
declare login_name text:=session_user;
begin
 if login_name<>'tw_attachment_cleanup_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_cleanup' then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit))
 or not pg_catalog.pg_has_role(login_name,'tw_attachment_cleanup','MEMBER')
 or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_cleanup') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER'))
 or not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_cleanup',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 -- Keep cleanup separately enabled after intake is disabled to avoid stranding existing capacity.
 perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled and ((p_mode='byos' and byos_cleanup_worker_enabled) or (p_mode='talaworks_managed' and managed_cleanup_worker_enabled)) for share;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if p_destination is null or p_fingerprint is null or p_fingerprint !~ '^[a-f0-9]{64}$' or not tw_identity.physical_binding_matches(p_destination,p_mode,p_fingerprint) then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
end $prior1$,$next1$
declare login_name text:=session_user;
begin
 if login_name='authenticator' and current_setting('role',true)='tw_attachment_http_cleanup' then
  if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 else
 if login_name<>'tw_attachment_cleanup_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_cleanup' then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit))
 or not pg_catalog.pg_has_role(login_name,'tw_attachment_cleanup','MEMBER')
 or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_cleanup') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER'))
 or not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_cleanup',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 end if;
 -- Keep cleanup separately enabled after intake is disabled to avoid stranding existing capacity.
 perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled and ((p_mode='byos' and byos_cleanup_worker_enabled) or (p_mode='talaworks_managed' and managed_cleanup_worker_enabled)) for share;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if p_destination is null or p_fingerprint is null or p_fingerprint !~ '^[a-f0-9]{64}$' or not tw_identity.physical_binding_matches(p_destination,p_mode,p_fingerprint) then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
end $next1$),
 ('tw_identity.require_released_output_runtime()','','void','s',$prior2$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and released_output_pages_enabled) then raise exception 'Released output pages unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $prior2$,$next2$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and released_output_pages_enabled) then raise exception 'Released output pages unavailable' using errcode='42501';end if;
 if session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer' then
  null;
 elsif session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then
  raise exception 'Access denied' using errcode='42501';
 end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $next2$),
 ('tw_identity.require_staff_output_runtime()','','void','s',$prior3$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and approval_output_enabled) then raise exception 'Staff output unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $prior3$,$next3$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and approval_output_enabled) then raise exception 'Staff output unavailable' using errcode='42501';end if;
 -- The HTTP branch can only enter via the existing machine-context preflight.
 if session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer' then
  null;
 elsif session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then
  raise exception 'Access denied' using errcode='42501';
 end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $next3$);

-- In a separately reviewed executable migration pin actual owner, OID,
-- signature, full metadata and approved body snapshot before execution.
-- Here the exact repository body match deliberately rejects formatting drift.
-- Do not normalize hosted text or substitute a guessed definition to pass.
CREATE TEMP TABLE adapter_before(
 signature text PRIMARY KEY, function_oid oid NOT NULL, owner_oid oid NOT NULL,
 metadata jsonb NOT NULL
) ON COMMIT DROP;
DO $before$
DECLARE e record; p record; helper oid; helper_owner oid;
BEGIN
 IF (SELECT count(*) FROM adapter_expected)<>4
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',oid,'MEMBER'))
 OR has_function_privilege('supabase_auth_admin','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'Expected inactive machine boundary missing'; END IF;
 FOR e IN SELECT * FROM adapter_expected LOOP
  SELECT f.* INTO p FROM pg_proc f WHERE f.oid=to_regprocedure(e.signature);
  IF NOT FOUND THEN RAISE EXCEPTION 'Missing canonical signature: %',e.signature; END IF;
  IF p.prokind<>'f' OR p.prosrc IS DISTINCT FROM e.prior_body
   OR regexp_replace(pg_get_function_identity_arguments(p.oid),'\s*,\s*',',','g') IS DISTINCT FROM e.arguments
   OR pg_get_function_result(p.oid) IS DISTINCT FROM e.result_type
   OR p.provolatile::text IS DISTINCT FROM e.volatility
   OR NOT p.prosecdef OR p.proretset OR NOT coalesce('search_path=""'=ANY(p.proconfig),false)
   OR (SELECT lanname FROM pg_language WHERE oid=p.prolang) IS DISTINCT FROM 'plpgsql'
  THEN RAISE EXCEPTION 'Canonical baseline mismatch: %',e.signature; END IF;
  INSERT INTO adapter_before VALUES(e.signature,p.oid,p.proowner,to_jsonb(p)-'prosrc');
 END LOOP;
 -- Canonical owners need only private schema usage and exact helper EXECUTE.
 -- Do not grant here; privately review actual owner and minimal grant deltas.
 -- Existing effective access alone is not a complete privilege proof.
 FOR e IN SELECT * FROM (VALUES
 ('tw_identity.attachment_runtime_preflight(uuid[])','tw_attachment_http_private.lifecycle_preflight(uuid[])','tw_attachment_http_owner'),
 ('tw_identity.require_bound_storage_cleanup(uuid,text,text)','tw_attachment_http_private.machine_ok(text)','tw_attachment_http_guard_owner')
 ) AS v(canonical,helper,expected_helper_owner) LOOP
  SELECT owner_oid INTO helper_owner FROM adapter_before WHERE signature=e.canonical;
  helper:=to_regprocedure(e.helper);
  IF helper IS NULL OR NOT EXISTS(SELECT 1 FROM pg_proc f JOIN pg_roles r ON r.oid=f.proowner
    WHERE f.oid=helper AND r.rolname=e.expected_helper_owner AND f.prosecdef
    AND coalesce('search_path=""'=ANY(f.proconfig),false))
   OR NOT has_schema_privilege(helper_owner,'tw_attachment_http_private','USAGE')
   OR NOT has_function_privilege(helper_owner,helper,'EXECUTE')
  THEN RAISE EXCEPTION 'Separate canonical owner/helper privilege review required'; END IF;
 END LOOP;
END $before$;

-- Only the four source-reviewed replacements. No ownership change, grant,
-- feature-gate change, new caller membership, registry write or hook activation.
create or replace function tw_identity.attachment_runtime_preflight(p_destinations uuid[]) returns boolean
language plpgsql stable security definer set search_path='' as $$
declare login_name text:=session_user; ok boolean;
begin
 -- HTTP-only candidate branch; legacy login/TLS checks below unchanged.
 if login_name='authenticator' and current_setting('role',true)='tw_attachment_http_transfer' then
  return tw_attachment_http_private.lifecycle_preflight(p_destinations);
 end if;
 if login_name<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then return false;end if;
 if p_destinations is null or cardinality(p_destinations) not between 1 and 32 or array_position(p_destinations,null) is not null or cardinality(p_destinations)<>(select count(distinct x) from unnest(p_destinations) x) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit)) then return false;end if;
 if not pg_catalog.pg_has_role(login_name,'tw_attachment_service','MEMBER') or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_service') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER')) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then return false;end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then return false;end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled) then return false;end if;
 select count(*)=cardinality(p_destinations) into ok from tw_identity.attachment_destinations where id=any(p_destinations) and tw_identity.runtime_destination_configured(id);
 return coalesce(ok,false);
end $$;

create or replace function tw_identity.require_bound_storage_cleanup(p_destination uuid,p_fingerprint text,p_mode text) returns void
language plpgsql security definer set search_path='' as $$
declare login_name text:=session_user;
begin
 if login_name='authenticator' and current_setting('role',true)='tw_attachment_http_cleanup' then
  if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 else
 if login_name<>'tw_attachment_cleanup_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_cleanup' then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit))
 or not pg_catalog.pg_has_role(login_name,'tw_attachment_cleanup','MEMBER')
 or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_cleanup') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER'))
 or not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_cleanup',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 end if;
 -- Keep cleanup separately enabled after intake is disabled to avoid stranding existing capacity.
 perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled and ((p_mode='byos' and byos_cleanup_worker_enabled) or (p_mode='talaworks_managed' and managed_cleanup_worker_enabled)) for share;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if p_destination is null or p_fingerprint is null or p_fingerprint !~ '^[a-f0-9]{64}$' or not tw_identity.physical_binding_matches(p_destination,p_mode,p_fingerprint) then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
end $$;

create or replace function tw_identity.require_released_output_runtime() returns void
language plpgsql stable security definer set search_path='' as $$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and released_output_pages_enabled) then raise exception 'Released output pages unavailable' using errcode='42501';end if;
 if session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer' then
  null;
 elsif session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then
  raise exception 'Access denied' using errcode='42501';
 end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $$;

create or replace function tw_identity.require_staff_output_runtime() returns void
language plpgsql stable security definer set search_path='' as $$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and approval_output_enabled) then raise exception 'Staff output unavailable' using errcode='42501';end if;
 -- The HTTP branch can only enter via the existing machine-context preflight.
 if session_user='authenticator' and current_setting('role',true)='tw_attachment_http_transfer' then
  null;
 elsif session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then
  raise exception 'Access denied' using errcode='42501';
 end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $$;

DO $after$
DECLARE e record; p record; b record;
BEGIN
 FOR e IN SELECT * FROM adapter_expected LOOP
  SELECT * INTO STRICT b FROM adapter_before WHERE signature=e.signature;
  SELECT f.* INTO STRICT p FROM pg_proc f WHERE f.oid=to_regprocedure(e.signature);
  IF p.oid IS DISTINCT FROM b.function_oid OR p.proowner IS DISTINCT FROM b.owner_oid
   OR (to_jsonb(p)-'prosrc') IS DISTINCT FROM b.metadata
   OR p.prosrc IS DISTINCT FROM e.next_body
  THEN RAISE EXCEPTION 'Unexpected canonical metadata or body change: %',e.signature; END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',oid,'MEMBER'))
 THEN RAISE EXCEPTION 'Machine boundary must stay inactive'; END IF;
END $after$;
ROLLBACK;
