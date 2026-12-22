-- After D1 processing and applicant pages. Reads only the caller's applications.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';

create function tw_identity.data_my_repeat_status(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); activity jsonb; pending jsonb;
begin
 perform tw_identity.require_data_processing();
 activity:=tw_identity.data_my_activity(p_org,p_group);

 -- Mirror data_repeat_check. A receipt without a workflow is still open.
 -- Use the same tie break as data_my_activity. Return just one open receipt.
 select jsonb_build_object(
   'openCount',count(*) over (),
   'openApplication',jsonb_build_object(
    'organizationId',r.org_id,'groupId',r.group_id,'submissionId',r.id,
    'receiptId',r.receipt_id,'submittedAt',r.submitted_at,'state',coalesce(w.state,'received')))
 into pending
 from tw_identity.data_submissions r
 left join tw_identity.data_case_workflow w on w.submission_id=r.id
 where r.applicant_id=a and r.org_id=p_org and r.group_id=p_group
  and r.status='submitted' and w.state is distinct from 'closed'
 order by r.submitted_at desc,r.id limit 1;
 return activity || coalesce(pending,'{"openCount":0,"openApplication":null}'::jsonb);
end $$;

create function public.tw_d1_my_repeat_status(p_org uuid,p_group uuid) returns jsonb
language sql stable security invoker set search_path='' as $$
 select tw_identity.data_my_repeat_status(p_org,p_group)
$$;
revoke all on function tw_identity.data_my_repeat_status(uuid,uuid),
 public.tw_d1_my_repeat_status(uuid,uuid) from public,anon,authenticated;
do $$begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.data_my_repeat_status(uuid,uuid),
   public.tw_d1_my_repeat_status(uuid,uuid) from service_role';
 end if;
end $$;
grant execute on function tw_identity.data_my_repeat_status(uuid,uuid),
 public.tw_d1_my_repeat_status(uuid,uuid) to authenticated;
commit;
