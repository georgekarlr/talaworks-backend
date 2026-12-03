-- Candidate RPC boundary, after private pagination migration. Never applied live.
begin;
alter table tw_identity.data_intake_gate add column attachment_pages_enabled boolean not null default false;
create function tw_identity.submitted_attachment_page_authorized(p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_pages_enabled) then
  raise exception 'Attachment pages unavailable' using errcode='42501';
 end if;
 return tw_identity.submitted_attachment_page(p_submission,p_after,p_limit);
end $$;
revoke all on function tw_identity.submitted_attachment_page_authorized(uuid,uuid,integer)
 from public,anon,authenticated,tw_attachment_cleanup,tw_attachment_service;
grant execute on function tw_identity.submitted_attachment_page_authorized(uuid,uuid,integer) to authenticated;
create function public.tw_d2_submitted_attachment_page(p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language sql stable security invoker set search_path='' as $$
 select tw_identity.submitted_attachment_page_authorized(p_submission,p_after,p_limit)
$$;
revoke all on function public.tw_d2_submitted_attachment_page(uuid,uuid,integer)
 from public,anon,authenticated,tw_attachment_cleanup,tw_attachment_service;
grant execute on function public.tw_d2_submitted_attachment_page(uuid,uuid,integer) to authenticated;
commit;
