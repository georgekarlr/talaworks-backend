-- Apply after D1 processing in a single transaction. Keep the legacy list intact.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create index if not exists data_submissions_received_order
 on tw_identity.data_submissions(org_id,submitted_at desc,id) where status='submitted';

create function tw_identity.data_staff_page(p_org uuid,p_after uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); result jsonb;
begin
 perform tw_identity.require_data_processing();
 if tw_identity.member_of(p_org,a) is not true then
  raise exception 'Access denied' using errcode='42501';
 end if;

 -- Resolve the boundary from the same authorized rows as the page. Keep
 -- timestamp precision in Postgres and break ties by submission ID.
 with visible as not materialized (
  select r.id,r.group_id,r.org_id,g.name,r.receipt_id,r.submitted_at
  from tw_identity.data_submissions r
  join tw_identity.groups g on g.org_id=r.org_id and g.id=r.group_id
  join tw_identity.group_grants x on x.org_id=r.org_id and x.group_id=r.group_id and x.principal_id=a
  where r.org_id=p_org and r.status='submitted' and (x.preset='Owner')=(g.owner_id=a)
 ), boundary as (
  select submitted_at from visible where id=p_after
 ), batch as (
  select v.* from visible v
  where p_after is null or v.submitted_at<(select submitted_at from boundary)
   or (v.submitted_at=(select submitted_at from boundary) and v.id>p_after)
  order by v.submitted_at desc,v.id limit 101
 ), page as (
  select * from batch order by submitted_at desc,id limit 100
 )
 select case when p_after is not null and not exists(select 1 from boundary) then null
 else jsonb_build_object(
  'items',coalesce(jsonb_agg(jsonb_build_object(
    'submissionId',q.id,'groupId',q.group_id,'organizationId',q.org_id,'groupName',q.name,
    'receiptId',q.receipt_id,'submittedAt',q.submitted_at,'state',coalesce(w.state,'received')
  ) order by q.submitted_at desc,q.id),'[]'::jsonb),
  'nextAfter',case when (select count(*) from batch)>100
    then (select id from page order by submitted_at,id desc limit 1) end)
 end into result
 from page q left join tw_identity.data_case_workflow w on w.submission_id=q.id;
 if result is null then raise exception 'Refresh received list' using errcode='40001';end if;
 return result;
end $$;

create function public.tw_d1_received_page(p_org uuid,p_after uuid) returns jsonb
language sql stable security invoker set search_path='' as $$
 select tw_identity.data_staff_page(p_org,p_after)
$$;
revoke all on function tw_identity.data_staff_page(uuid,uuid),public.tw_d1_received_page(uuid,uuid)
 from public,anon,authenticated;
do $$begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.data_staff_page(uuid,uuid),public.tw_d1_received_page(uuid,uuid) from service_role';
 end if;
end $$;
grant execute on function tw_identity.data_staff_page(uuid,uuid),public.tw_d1_received_page(uuid,uuid) to authenticated;
commit;
