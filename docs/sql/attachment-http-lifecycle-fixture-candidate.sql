-- DISPOSABLE DOMAIN FIXTURE ONLY. Not a production migration.
begin;
do $$begin
 if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;
end $$;
-- Existing lifecycle functions call attachment_runtime_preflight internally.
-- Preserve the entire legacy branch. The new branch is limited to guarded
-- HTTP calls, revalidates the original machine identity and physical manifest.
-- Context alone grants nothing; machine roles have no execute on this helper
-- or the underlying preflight/domain functions.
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
alter function tw_attachment_http_private.lifecycle_preflight(uuid[]) owner to tw_attachment_http_owner;
grant select(file_lifecycle_enabled) on tw_identity.data_intake_gate to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.lifecycle_preflight(uuid[]) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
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
-- Existing function ACL preserved by CREATE OR REPLACE.
grant execute on function tw_identity.service_file_control(uuid,uuid,uuid[]) to tw_attachment_http_owner;
create function tw_attachment_http_private.file_control(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_control(p_org,p_group,ids);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_file_control(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_control(p_actor,p_session,p_manifest,p_org,p_group) $f$;
alter function tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid),public.tw_attachment_http_file_control(uuid,uuid,jsonb,uuid,uuid) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid),public.tw_attachment_http_file_control(uuid,uuid,jsonb,uuid,uuid) to tw_attachment_http_transfer;
grant execute on function tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[]) to tw_attachment_http_owner;
create function tw_attachment_http_private.file_open(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_open_file_intake(p_org,p_group,p_revision,true,ids);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_file_open(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_revision integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_open(p_actor,p_session,p_manifest,p_org,p_group,p_revision) $f$;
alter function tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer),public.tw_attachment_http_file_open(uuid,uuid,jsonb,uuid,uuid,integer) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer),public.tw_attachment_http_file_open(uuid,uuid,jsonb,uuid,uuid,integer) to tw_attachment_http_transfer;
grant execute on function tw_identity.service_file_form(uuid,uuid,uuid[]) to tw_attachment_http_owner;
create function tw_attachment_http_private.file_form(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_form(p_org,p_group,ids);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_file_form(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_form(p_actor,p_session,p_manifest,p_org,p_group) $f$;
alter function tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid),public.tw_attachment_http_file_form(uuid,uuid,jsonb,uuid,uuid) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid),public.tw_attachment_http_file_form(uuid,uuid,jsonb,uuid,uuid) to tw_attachment_http_transfer;
grant execute on function tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[]) to tw_attachment_http_owner;
create function tw_attachment_http_private.file_create(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_version integer,p_key uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_create(p_org,p_group,p_version,p_key,ids);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_file_create(p_actor uuid,p_session uuid,p_manifest jsonb,p_org uuid,p_group uuid,p_version integer,p_key uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_create(p_actor,p_session,p_manifest,p_org,p_group,p_version,p_key) $f$;
alter function tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid),public.tw_attachment_http_file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid),public.tw_attachment_http_file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid) to tw_attachment_http_transfer;
grant execute on function tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[]) to tw_attachment_http_owner;
create function tw_attachment_http_private.file_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_revision integer,p_command text,p_values jsonb) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); ids uuid[]; result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 select array_agg((x->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) x;
 result:=tw_identity.service_file_command(p_submission,p_revision,p_command,p_values,ids);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_file_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_revision integer,p_command text,p_values jsonb) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.file_command(p_actor,p_session,p_manifest,p_submission,p_revision,p_command,p_values) $f$;
alter function tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb),public.tw_attachment_http_file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb),public.tw_attachment_http_file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb) to tw_attachment_http_transfer;
commit;
