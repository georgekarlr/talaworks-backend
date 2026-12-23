-- 13D7Q: CANONICAL ADAPTER RESTORATION REVIEW DRAFT. NEVER APPLY AS-IS.
-- Only for independently verified never-activated adapter state. Does not
-- restore data or prove cessation; no automatic rollback for uncertain work.
-- A real rollback must pin private installed metadata/ACL snapshot and exact
-- prior definitions, review later dependencies, and get separate authorization.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
DO $review$ BEGIN RAISE EXCEPTION '13D7Q rollback review draft: not authorized for execution'; END $review$;
DO $installer$ BEGIN IF current_user<>session_user THEN RAISE EXCEPTION 'Installer identity not pinned'; END IF; END $installer$;
LOCK TABLE tw_attachment_http_private.registry IN ACCESS EXCLUSIVE MODE;
CREATE TEMP TABLE adapter_restore(signature text PRIMARY KEY, current_body text NOT NULL, prior_body text NOT NULL) ON COMMIT DROP;
INSERT INTO adapter_restore VALUES
 ('tw_identity.attachment_runtime_preflight(uuid[])',$next0$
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
end $next0$,$prior0$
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
end $prior0$),
 ('tw_identity.require_bound_storage_cleanup(uuid,text,text)',$next1$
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
end $next1$,$prior1$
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
end $prior1$),
 ('tw_identity.require_released_output_runtime()',$next2$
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
end $next2$,$prior2$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and released_output_pages_enabled) then raise exception 'Released output pages unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $prior2$),
 ('tw_identity.require_staff_output_runtime()',$next3$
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
end $next3$,$prior3$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and approval_output_enabled) then raise exception 'Staff output unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $prior3$);
CREATE TEMP TABLE adapter_restore_before(signature text PRIMARY KEY,function_oid oid NOT NULL,metadata jsonb NOT NULL) ON COMMIT DROP;
DO $before$
DECLARE e record; p record;
BEGIN
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',oid,'MEMBER'))
 OR has_function_privilege('supabase_auth_admin','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE')
 THEN RAISE EXCEPTION 'Never-activated boundary review required'; END IF;
 FOR e IN SELECT * FROM adapter_restore LOOP
  SELECT f.* INTO STRICT p FROM pg_proc f WHERE f.oid=to_regprocedure(e.signature);
  IF p.prosrc IS DISTINCT FROM e.current_body THEN RAISE EXCEPTION 'Adapter rollback body mismatch'; END IF;
  INSERT INTO adapter_restore_before VALUES(e.signature,p.oid,to_jsonb(p)-'prosrc');
 END LOOP;
END $before$;
create or replace function tw_identity.require_staff_output_runtime() returns void
language plpgsql stable security definer set search_path='' as $$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and approval_output_enabled) then raise exception 'Staff output unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $$;

create or replace function tw_identity.require_released_output_runtime() returns void
language plpgsql stable security definer set search_path='' as $$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and released_output_pages_enabled) then raise exception 'Released output pages unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $$;

create or replace function tw_identity.require_bound_storage_cleanup(p_destination uuid,p_fingerprint text,p_mode text) returns void
language plpgsql security definer set search_path='' as $$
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
end $$;

create or replace function tw_identity.attachment_runtime_preflight(p_destinations uuid[]) returns boolean
language plpgsql stable security definer set search_path='' as $$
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
end $$;
DO $after$
DECLARE e record; b record; p record;
BEGIN
 FOR e IN SELECT * FROM adapter_restore LOOP
  SELECT * INTO STRICT b FROM adapter_restore_before WHERE signature=e.signature;
  SELECT f.* INTO STRICT p FROM pg_proc f WHERE f.oid=to_regprocedure(e.signature);
  IF p.oid IS DISTINCT FROM b.function_oid OR (to_jsonb(p)-'prosrc') IS DISTINCT FROM b.metadata
   OR p.prosrc IS DISTINCT FROM e.prior_body THEN RAISE EXCEPTION 'Rollback metadata or body mismatch'; END IF;
 END LOOP;
END $after$;
-- No revocations: this adapter draft introduced none. Any separately approved
-- helper grant delta must be restored separately from recorded prior ACLs.
ROLLBACK;
