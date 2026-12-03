-- Candidate restricted read-only release API. No grants to underlying output functions.
begin;
alter table tw_identity.data_intake_gate add column released_output_pages_enabled boolean not null default false;
create function tw_identity.require_released_output_runtime() returns void
language plpgsql stable security definer set search_path='' as $$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and released_output_pages_enabled) then raise exception 'Released output pages unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $$;
create function tw_identity.service_released_output_page(p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 perform tw_identity.require_released_output_runtime();
 return tw_identity.released_output_page(p_submission,p_after,p_limit);
end $$;
create function tw_identity.service_released_output_target(p_submission uuid,p_attachment uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 perform tw_identity.require_released_output_runtime();
 return tw_identity.service_output_read_target(p_submission,p_attachment);
end $$;
revoke all on function tw_identity.require_released_output_runtime(),tw_identity.service_released_output_page(uuid,uuid,integer),tw_identity.service_released_output_target(uuid,uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
grant execute on function tw_identity.service_released_output_page(uuid,uuid,integer),tw_identity.service_released_output_target(uuid,uuid) to tw_attachment_service;
commit;
