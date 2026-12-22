-- Apply after D1 data intake. Existing clients keep the original list.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

create index data_submissions_applicant_order
 on tw_identity.data_submissions(applicant_id,created_at desc,id) where status<>'discarded';
create index data_submissions_applicant_group_receipt
 on tw_identity.data_submissions(applicant_id,group_id,submitted_at desc,id) where status='submitted';

-- Summary only. Never return saved answers, creation keys or an applicant ID.
create function tw_identity.applicant_summary(r tw_identity.data_submissions) returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object('submissionId',r.id,'organizationId',r.org_id,'groupId',r.group_id,
  'ruleVersion',r.rule_version,'status',r.status,'createdAt',r.created_at,'updatedAt',r.updated_at,
  'submittedAt',r.submitted_at,'receiptId',r.receipt_id,
  'intakeMode',coalesce(tw_identity.data_submission_projection(r)->>'intakeMode','data_only'))
$$;
revoke all on function tw_identity.applicant_summary(tw_identity.data_submissions) from public,anon,authenticated;

create function tw_identity.data_my_page(p_after uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); boundary timestamptz; result jsonb;
begin
 perform tw_identity.require_data_intake();
 if p_after is not null then
  select created_at into boundary from tw_identity.data_submissions
   where id=p_after and applicant_id=a and status<>'discarded';
  if not found then raise exception 'Refresh submission list' using errcode='40001';end if;
 end if;
 with batch as (
  select r as item,r.id,r.created_at from tw_identity.data_submissions r
  where r.applicant_id=a and r.status<>'discarded'
   and (p_after is null or r.created_at<boundary or (r.created_at=boundary and r.id>p_after))
  order by r.created_at desc,r.id limit 101
 ), page as (
  select * from batch order by created_at desc,id limit 100
 )
 select jsonb_build_object(
  'items',coalesce(jsonb_agg(tw_identity.applicant_summary(item) order by created_at desc,id),'[]'::jsonb),
  'nextAfter',case when (select count(*) from batch)>100 then
    (select id from page order by created_at,id desc limit 1) end)
 into result from page;
 return result;
end $$;

-- A draft may predate both the current form and the newest hundred rows.
create function tw_identity.data_my_activity(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); result jsonb;
begin
 perform tw_identity.require_data_intake();
 with mine as not materialized (
  select r as item,r.status,r.submitted_at,r.id from tw_identity.data_submissions r
  where r.applicant_id=a and r.org_id=p_org and r.group_id=p_group
 ), activity as (
  select item from mine where status='draft'
  union all
  (select item from mine where status='submitted' order by submitted_at desc,id limit 1)
 )
 select jsonb_build_object('items',coalesce(jsonb_agg(tw_identity.applicant_summary(item)),'[]'::jsonb))
 into result from activity;
 return result;
end $$;

create function public.tw_d1_my_page(p_after uuid) returns jsonb
language sql stable security invoker set search_path='' as $$
 select tw_identity.data_my_page(p_after)
$$;
create function public.tw_d1_my_activity(p_org uuid,p_group uuid) returns jsonb
language sql stable security invoker set search_path='' as $$
 select tw_identity.data_my_activity(p_org,p_group)
$$;
revoke all on function tw_identity.data_my_page(uuid),tw_identity.data_my_activity(uuid,uuid),
 public.tw_d1_my_page(uuid),public.tw_d1_my_activity(uuid,uuid) from public,anon,authenticated;
do $$begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.applicant_summary(tw_identity.data_submissions),
   tw_identity.data_my_page(uuid),tw_identity.data_my_activity(uuid,uuid),
   public.tw_d1_my_page(uuid),public.tw_d1_my_activity(uuid,uuid) from service_role';
 end if;
end $$;
grant execute on function tw_identity.data_my_page(uuid),tw_identity.data_my_activity(uuid,uuid),
 public.tw_d1_my_page(uuid),public.tw_d1_my_activity(uuid,uuid) to authenticated;
commit;
