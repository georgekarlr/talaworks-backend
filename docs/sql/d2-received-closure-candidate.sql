-- Local candidate after D1 received pages and D2 output acknowledgment.
-- Keep both original list functions and their callers unchanged.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';

-- The only input to the join is the actor's authorized page. Do not accept
-- a client-supplied array of submission IDs or expose private receipt data.
create function tw_identity.received_closure(p_org uuid,p_after uuid,p_paged boolean)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare page jsonb; rows_json jsonb;
begin
 if p_paged is null or (not p_paged and p_after is not null) then
  raise exception 'Invalid received boundary' using errcode='22023';
 end if;
 if tw_identity.member_of(p_org,tw_identity.actor()) is not true then
  raise exception 'Access denied' using errcode='42501';
 end if;
 page:=case when p_paged then tw_identity.data_staff_page(p_org,p_after)
            else tw_identity.data_staff_list(p_org) end;
 select coalesce(jsonb_agg(
  case when q.item->>'state' in ('approved','rejected') then
   q.item || jsonb_build_object('closureStatus',case
    when r.submission_id is null then 'not_required'
    when r.acknowledged_at is null then 'awaiting_confirmation'
    else 'confirmed' end)
   else q.item end order by q.position),'[]'::jsonb)
 into rows_json
 from jsonb_array_elements(page->'items') with ordinality as q(item,position)
 left join tw_identity.output_receipts r
  on q.item->>'state'='approved' and r.submission_id=(q.item->>'submissionId')::uuid;
 return jsonb_set(page,'{items}',rows_json);
end $$;

create function public.tw_d2_received_closure(p_org uuid,p_after uuid,p_paged boolean)
returns jsonb language sql stable security invoker set search_path='' as $$
 select tw_identity.received_closure(p_org,p_after,p_paged)
$$;
revoke all on function tw_identity.received_closure(uuid,uuid,boolean),
 public.tw_d2_received_closure(uuid,uuid,boolean) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
do $$begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.received_closure(uuid,uuid,boolean),public.tw_d2_received_closure(uuid,uuid,boolean) from service_role';
 end if;
end $$;
grant execute on function tw_identity.received_closure(uuid,uuid,boolean),
 public.tw_d2_received_closure(uuid,uuid,boolean) to authenticated;
commit;
