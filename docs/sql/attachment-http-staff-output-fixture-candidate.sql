-- Disposable domain fixture only; not a migration or hosted role registration.
begin;
do $$begin
 if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;
end $$;
-- Preserve the staff gates and legacy SQL login checks. The existing
-- HTTP lifecycle preflight additionally verifies original machine claims,
-- physical manifest and base runtime/file lifecycle gates. No direct grant
-- to that preflight, the original service functions, or domain mutations.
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
grant execute on function tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer) to tw_attachment_http_owner;
create function tw_attachment_http_private.staff_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_revision integer,p_discover boolean,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_staff_output_page(p_submission,p_case_revision,p_revision,p_discover,p_after,p_limit);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_staff_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_revision integer,p_discover boolean,p_after uuid,p_limit integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_output_page(p_actor,p_session,p_manifest,p_submission,p_case_revision,p_revision,p_discover,p_after,p_limit) $f$;
alter function tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer),public.tw_attachment_http_staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer),public.tw_attachment_http_staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer) to tw_attachment_http_transfer;
grant execute on function tw_identity.service_staff_output_command(uuid,integer,jsonb) to tw_attachment_http_owner;
create function tw_attachment_http_private.staff_output_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_command jsonb) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_staff_output_command(p_submission,p_case_revision,p_command);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_staff_output_command(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_case_revision integer,p_command jsonb) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.staff_output_command(p_actor,p_session,p_manifest,p_submission,p_case_revision,p_command) $f$;
alter function tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb),public.tw_attachment_http_staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb),public.tw_attachment_http_staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb) to tw_attachment_http_transfer;
commit;
