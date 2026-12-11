-- 13D10F: install inactive, retained domain RPCs and narrow adapters.
-- Actual production service signatures/ACLs and adapter bodies discovered
-- before installation. No obsolete transfer/multipart/cleanup RPCs.
-- No external role execution, identity registration, storage gate or
-- credential changes. Existing canonical v2 migration remains pending.
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='30s';
DO $install$
DECLARE owner_oid oid; installer_oid oid; function_spec record; sig text;
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry IN ACCESS EXCLUSIVE MODE;
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid JOIN pg_catalog.pg_roles mm ON mm.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE rr.rolname='tw_attachment_http_owner' AND mm.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=1 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid WHERE rr.rolname='tw_attachment_http_owner')=1) THEN RAISE EXCEPTION 'Unexpected installer membership';END IF;
 SELECT oid INTO STRICT owner_oid FROM pg_catalog.pg_roles WHERE rolname='tw_attachment_http_owner'
 AND NOT (rolcanlogin OR rolinherit OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls);
 SELECT oid INTO STRICT installer_oid FROM pg_catalog.pg_roles WHERE rolname='postgres';
 IF EXISTS(SELECT 1 FROM pg_catalog.pg_auth_members WHERE member=owner_oid)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR pg_catalog.has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles rr WHERE rr.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_catalog.pg_has_role('authenticator',rr.oid,'MEMBER'))
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL pg_catalog.jsonb_each(pg_catalog.to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname IN ('tw_attachment_api_login','tw_attachment_cleanup_login') AND rolcanlogin)
 THEN RAISE EXCEPTION 'Foundation not inactive';END IF;
 IF EXISTS(SELECT 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND left(p.proname,19)='tw_attachment_http_')
 OR EXISTS(SELECT 1 FROM (VALUES ('tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)'),('tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid)'),('tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid)'),('tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer)'),('tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid)'),('tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid)'),('tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb)'),('tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text)'),('tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer)'),('tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid)'),('tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)'),('tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)')) v(s) WHERE pg_catalog.to_regprocedure(v.s) IS NOT NULL)
 THEN RAISE EXCEPTION 'Operation RPC collision';END IF;
 FOREACH sig IN ARRAY ARRAY['tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)',
 'tw_identity.service_attachment_read_target(uuid,uuid)',
 'tw_identity.service_file_control(uuid,uuid,uuid[])',
 'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])',
 'tw_identity.service_file_form(uuid,uuid,uuid[])',
 'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])',
 'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])',
 'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)',
 'tw_identity.service_released_output_page(uuid,uuid,integer)',
 'tw_identity.service_released_output_target(uuid,uuid)',
 'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)',
 'tw_identity.service_staff_output_command(uuid,integer,jsonb)'] LOOP
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure(sig)
 AND p.proowner=installer_oid AND p.prosecdef AND p.prorettype='jsonb'::regtype AND NOT p.proretset
 AND p.proacl::text='{postgres=X/postgres,tw_attachment_service=X/postgres}')
 THEN RAISE EXCEPTION 'Unexpected retained service contract: %',sig;END IF;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid='tw_attachment_http_private.lifecycle_preflight(uuid[])'::regprocedure AND p.proowner=owner_oid AND p.prosecdef)
 THEN RAISE EXCEPTION 'Missing private lifecycle binding';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('tw_identity.attachment_runtime_preflight(uuid[])') AND p.proowner=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='postgres') AND p.prosecdef AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres,tw_attachment_service=X/postgres}' AND coalesce('search_path=""'=ANY(p.proconfig),false) AND pg_catalog.btrim(p.prosrc,E' \n\r\t')=$prior_0$declare login_name text:=session_user; ok boolean;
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
end$prior_0$) THEN RAISE EXCEPTION 'Canonical adapter source mismatch: attachment_runtime_preflight';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('tw_identity.require_released_output_runtime()') AND p.proowner=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='postgres') AND p.prosecdef AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres}' AND coalesce('search_path=""'=ANY(p.proconfig),false) AND pg_catalog.btrim(p.prosrc,E' \n\r\t')=$prior_2$declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and released_output_pages_enabled) then raise exception 'Released output pages unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end$prior_2$) THEN RAISE EXCEPTION 'Canonical adapter source mismatch: require_released_output_runtime';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('tw_identity.require_staff_output_runtime()') AND p.proowner=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='postgres') AND p.prosecdef AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres}' AND coalesce('search_path=""'=ANY(p.proconfig),false) AND pg_catalog.btrim(p.prosrc,E' \n\r\t')=$prior_3$declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and approval_output_enabled) then raise exception 'Staff output unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end$prior_3$) THEN RAISE EXCEPTION 'Canonical adapter source mismatch: require_staff_output_runtime';END IF;

 -- Existing exact canonical domain calls are not made public. Only the
 -- dedicated NOLOGIN owner can call the retained operation services.
 GRANT EXECUTE ON FUNCTION tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),
 tw_identity.service_attachment_read_target(uuid,uuid),
 tw_identity.service_file_control(uuid,uuid,uuid[]),
 tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[]),
 tw_identity.service_file_form(uuid,uuid,uuid[]),
 tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[]),
 tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[]),
 tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text),
 tw_identity.service_released_output_page(uuid,uuid,integer),
 tw_identity.service_released_output_target(uuid,uuid),
 tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer),
 tw_identity.service_staff_output_command(uuid,integer,jsonb) TO tw_attachment_http_owner;
 create function tw_attachment_http_private.reserve(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_reserve_attachment(p_submission,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.read_target(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_attachment uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_attachment_read_target(p_submission,p_attachment);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.file_control(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_control(p_org,p_group,ids);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.file_open(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_open_file_intake(p_org,p_group,p_revision,true,ids);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.file_form(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_form(p_org,p_group,ids);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.file_create(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_version integer,p_key uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_create(p_org,p_group,p_version,p_key,ids);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.file_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_revision integer,p_command text,p_values jsonb) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_command(p_submission,p_revision,p_command,p_values,ids);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.output_reserve(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);

 result:=tw_identity.service_reserve_output_attachment(p_submission,p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.released_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_released_output_page(p_submission,p_after,p_limit);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.released_output_target(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_attachment uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_released_output_target(p_submission,p_attachment);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.staff_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_revision integer,p_discover boolean,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_staff_output_page(p_submission,p_case_revision,p_revision,p_discover,p_after,p_limit);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;

 create function tw_attachment_http_private.staff_output_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_command jsonb) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_singular text:=current_setting('request.jwt.claim',true); original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(original_singular,''),nullif(original_claims,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_staff_output_command(p_submission,p_case_revision,p_command);
 perform set_config('request.jwt.claim',coalesce(original_singular,''),true);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
 create function public.tw_attachment_http_reserve(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.reserve(p_actor,p_session,p_submission,p_manifest,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256) $f$;

 create function public.tw_attachment_http_read_target(p_actor uuid,p_session uuid,p_submission uuid,p_manifest jsonb,p_attachment uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.read_target(p_actor,p_session,p_submission,p_manifest,p_attachment) $f$;

 create function public.tw_attachment_http_file_control(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_control(p_actor,p_session,p_manifest,p_org,p_group) $f$;

 create function public.tw_attachment_http_file_open(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_revision integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_open(p_actor,p_session,p_manifest,p_org,p_group,p_revision) $f$;

 create function public.tw_attachment_http_file_form(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_form(p_actor,p_session,p_manifest,p_org,p_group) $f$;

 create function public.tw_attachment_http_file_create(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_version integer,p_key uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_create(p_actor,p_session,p_manifest,p_org,p_group,p_version,p_key) $f$;

 create function public.tw_attachment_http_file_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_revision integer,p_command text,p_values jsonb) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_command(p_actor,p_session,p_manifest,p_submission,p_revision,p_command,p_values) $f$;

 create function public.tw_attachment_http_output_reserve(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.output_reserve(p_actor,p_session,p_manifest,p_submission,p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256) $f$;

 create function public.tw_attachment_http_released_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.released_output_page(p_actor,p_session,p_manifest,p_submission,p_after,p_limit) $f$;

 create function public.tw_attachment_http_released_output_target(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_attachment uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.released_output_target(p_actor,p_session,p_manifest,p_submission,p_attachment) $f$;

 create function public.tw_attachment_http_staff_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_revision integer,p_discover boolean,p_after uuid,p_limit integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_output_page(p_actor,p_session,p_manifest,p_submission,p_case_revision,p_revision,p_discover,p_after,p_limit) $f$;

 create function public.tw_attachment_http_staff_output_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_command jsonb) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_output_command(p_actor,p_session,p_manifest,p_submission,p_case_revision,p_command) $f$;
 REVOKE ALL ON FUNCTION tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text),
 tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid),
 tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid),
 tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer),
 tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid),
 tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid),
 tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb),
 tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text),
 tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer),
 tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid),
 tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer),
 tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb),
 public.tw_attachment_http_reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text),
 public.tw_attachment_http_read_target(uuid,uuid,uuid,jsonb,uuid),
 public.tw_attachment_http_file_control(uuid,uuid,jsonb,uuid,uuid),
 public.tw_attachment_http_file_open(uuid,uuid,jsonb,uuid,uuid,integer),
 public.tw_attachment_http_file_form(uuid,uuid,jsonb,uuid,uuid),
 public.tw_attachment_http_file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid),
 public.tw_attachment_http_file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb),
 public.tw_attachment_http_output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text),
 public.tw_attachment_http_released_output_page(uuid,uuid,jsonb,uuid,uuid,integer),
 public.tw_attachment_http_released_output_target(uuid,uuid,jsonb,uuid,uuid),
 public.tw_attachment_http_staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer),
 public.tw_attachment_http_staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_api_login,tw_attachment_cleanup,tw_attachment_cleanup_login;

 GRANT tw_attachment_http_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
 IF NOT pg_catalog.pg_has_role('postgres','tw_attachment_http_owner','SET') THEN RAISE EXCEPTION 'Temporary installer SET unavailable';END IF;
 GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer) OWNER TO tw_attachment_http_owner;
 ALTER FUNCTION tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb) OWNER TO tw_attachment_http_owner;
 REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_owner;
 SET LOCAL ROLE tw_attachment_http_owner;
 -- Existing canonical adapter owner invokes only the exact preflight.
 GRANT EXECUTE ON FUNCTION tw_attachment_http_private.lifecycle_preflight(uuid[]) TO postgres;
 RESET ROLE;
 REVOKE tw_attachment_http_owner FROM postgres GRANTED BY postgres RESTRICT;
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid JOIN pg_catalog.pg_roles mm ON mm.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE rr.rolname='tw_attachment_http_owner' AND mm.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=1 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid WHERE rr.rolname='tw_attachment_http_owner')=1) THEN RAISE EXCEPTION 'Installer membership not restored';END IF;
 -- Preserve legacy branches, retain exact canonical ownership and ACL.
 -- Cleanup adapter intentionally excluded. All original gates remain.
 CREATE OR REPLACE FUNCTION tw_identity.attachment_runtime_preflight(p_destinations uuid[]) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $adapter_0$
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
end
$adapter_0$;

 CREATE OR REPLACE FUNCTION tw_identity.require_released_output_runtime() RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $adapter_2$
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
end
$adapter_2$;

 CREATE OR REPLACE FUNCTION tw_identity.require_staff_output_runtime() RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $adapter_3$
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
end
$adapter_3$;

 -- In-transaction installation invariants. No RPC invocations.
 FOR function_spec IN SELECT p.oid,p.proowner,p.prosecdef,p.proconfig,v.private FROM (VALUES
 ('tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)',true),
 ('tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid)',true),
 ('tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid)',true),
 ('tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer)',true),
 ('tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid)',true),
 ('tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid)',true),
 ('tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb)',true),
 ('tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text)',true),
 ('tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer)',true),
 ('tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid)',true),
 ('tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)',true),
 ('tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)',true),
 ('public.tw_attachment_http_reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)',false),
 ('public.tw_attachment_http_read_target(uuid,uuid,uuid,jsonb,uuid)',false),
 ('public.tw_attachment_http_file_control(uuid,uuid,jsonb,uuid,uuid)',false),
 ('public.tw_attachment_http_file_open(uuid,uuid,jsonb,uuid,uuid,integer)',false),
 ('public.tw_attachment_http_file_form(uuid,uuid,jsonb,uuid,uuid)',false),
 ('public.tw_attachment_http_file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid)',false),
 ('public.tw_attachment_http_file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb)',false),
 ('public.tw_attachment_http_output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text)',false),
 ('public.tw_attachment_http_released_output_page(uuid,uuid,jsonb,uuid,uuid,integer)',false),
 ('public.tw_attachment_http_released_output_target(uuid,uuid,jsonb,uuid,uuid)',false),
 ('public.tw_attachment_http_staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)',false),
 ('public.tw_attachment_http_staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)',false)) v(s,private) LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(v.s)
 LOOP
 IF function_spec.oid IS NULL OR function_spec.proowner IS DISTINCT FROM (CASE WHEN function_spec.private THEN owner_oid ELSE installer_oid END)
 OR function_spec.prosecdef IS DISTINCT FROM function_spec.private
 OR coalesce('search_path=""'=ANY(function_spec.proconfig),false) IS NOT TRUE
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_proc p CROSS JOIN LATERAL pg_catalog.aclexplode(coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))) a WHERE p.oid=function_spec.oid AND a.grantee<>p.proowner)
 OR EXISTS(SELECT 1 FROM pg_catalog.pg_roles rr WHERE rr.rolname IN ('anon','authenticated','service_role','authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner','tw_attachment_service','tw_attachment_api_login','tw_attachment_cleanup','tw_attachment_cleanup_login') AND pg_catalog.has_function_privilege(rr.oid,function_spec.oid,'EXECUTE'))
 THEN RAISE EXCEPTION 'Unexpected retained RPC ACL';END IF;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('tw_identity.attachment_runtime_preflight(uuid[])') AND p.proowner=installer_oid AND p.prosecdef AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres,tw_attachment_service=X/postgres}') THEN RAISE EXCEPTION 'Canonical adapter ACL changed';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('tw_identity.require_released_output_runtime()') AND p.proowner=installer_oid AND p.prosecdef AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres}') THEN RAISE EXCEPTION 'Canonical adapter ACL changed';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('tw_identity.require_staff_output_runtime()') AND p.proowner=installer_oid AND p.prosecdef AND p.provolatile='s' AND p.proacl::text='{postgres=X/postgres}') THEN RAISE EXCEPTION 'Canonical adapter ACL changed';END IF;
 IF EXISTS(SELECT 1 FROM tw_attachment_http_private.registry) OR pg_catalog.has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR pg_catalog.has_schema_privilege(owner_oid,'tw_attachment_http_private','CREATE')
 THEN RAISE EXCEPTION 'Machine boundary must remain inactive';END IF;
END $install$;
