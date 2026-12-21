-- Disposable-only released approval output read RPC candidate.
begin;
do $$begin if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;end $$;
-- Preserve original SQL authorization; the HTTP branch must pass the
-- existing verified machine-context and physical manifest preflight.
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
grant execute on function tw_identity.service_released_output_page(uuid,uuid,integer) to tw_attachment_http_owner;
create function tw_attachment_http_private.released_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_released_output_page(p_submission,p_after,p_limit);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_released_output_page(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.released_output_page(p_actor,p_session,p_manifest,p_submission,p_after,p_limit) $f$;
alter function tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer),public.tw_attachment_http_released_output_page(uuid,uuid,jsonb,uuid,uuid,integer) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer),public.tw_attachment_http_released_output_page(uuid,uuid,jsonb,uuid,uuid,integer) to tw_attachment_http_transfer;
grant execute on function tw_identity.service_released_output_target(uuid,uuid) to tw_attachment_http_owner;
create function tw_attachment_http_private.released_output_target(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_attachment uuid) returns jsonb
language plpgsql security definer set search_path='' as $f$
declare original_claims text:=current_setting('request.jwt.claims',true); original_sub text:=current_setting('request.jwt.claim.sub',true); original_manifest text:=current_setting('tw.runtime_destinations',true); original_machine text:=current_setting('tw.http_machine_claims',true); result jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',original_claims,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 result:=tw_identity.service_released_output_target(p_submission,p_attachment);
 perform set_config('request.jwt.claims',coalesce(original_claims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(original_sub,''),true);
 perform set_config('tw.runtime_destinations',coalesce(original_manifest,''),true);
 perform set_config('tw.http_machine_claims',coalesce(original_machine,''),true);
 return result;
end $f$;
create function public.tw_attachment_http_released_output_target(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_attachment uuid) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.released_output_target(p_actor,p_session,p_manifest,p_submission,p_attachment) $f$;
alter function tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid),public.tw_attachment_http_released_output_target(uuid,uuid,jsonb,uuid,uuid) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid),public.tw_attachment_http_released_output_target(uuid,uuid,jsonb,uuid,uuid) to tw_attachment_http_transfer;
commit;
