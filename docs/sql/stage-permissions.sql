-- Stage restrictions can narrow an existing staff grant. They never grant membership.
set local lock_timeout='4s';
create table tw_identity.stage_limits_v1(
 org_id uuid not null,group_id uuid not null,principal_id uuid not null,stage_id uuid not null,
 permission text not null check(permission in ('read','none')),
 primary key(org_id,group_id,principal_id,stage_id)
);
alter table tw_identity.stage_limits_v1 enable row level security;
revoke all on tw_identity.stage_limits_v1 from public,anon,authenticated,service_role;
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.stage_limits_v1
 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.stage_limits_v1
 for each statement execute function tw_identity.deny_unmetered_database_truncate_v1();

-- Each staff operation still checks its existing membership, duty and decision rules.
-- A receipt covering multiple form stages gets the lowest access across its actual path.
create function tw_identity.stage_access_v1(s tw_identity.data_submissions, who uuid)
returns int language plpgsql stable security definer set search_path='' as $$
declare role_name text; level_no int; restricted int;
begin
 select k.preset into role_name from tw_identity.group_grants k
 where k.org_id=s.org_id and k.group_id=s.group_id and k.principal_id=who;
 if role_name is null or who is null then return 0;end if;
 if role_name='Owner' then return 2;end if;
 level_no:=case when role_name='Viewer' then 1 else 2 end;
 if s.interactive_state is null or not exists(select from tw_identity.stage_limits_v1 l
    where l.org_id=s.org_id and l.group_id=s.group_id and l.principal_id=who)
 then return level_no;end if;
 select min(case when l.permission='none' then 0 when l.permission='read' then 1 else 2 end) into restricted
 from tw_identity.intake_rule_versions v cross join lateral jsonb_array_elements(v.interactive_definition->'forms') f
 left join tw_identity.stage_limits_v1 l on l.org_id=s.org_id and l.group_id=s.group_id
   and l.principal_id=who and l.stage_id=(f->>'stage')::uuid
 where v.org_id=s.org_id and v.group_id=s.group_id and v.version=s.rule_version
  and s.interactive_state->'path' ? (f->>'id');
 return least(level_no,coalesce(restricted,0));
end $$;
-- Traverse only submitted visits inside the current organization, group and applicant.
-- A blocked predecessor contributes no identifier, status, title or messages.
create function tw_identity.review_steps_v1(r tw_identity.data_submissions, who uuid)
returns jsonb language sql stable security definer set search_path='' as $$
 with recursive family(id) as (
  select r.id union
  select s.id from family b cross join lateral (
   select child_id other from tw_identity.stage_visits_v1 where source_id=b.id
   union all select source_id from tw_identity.stage_visits_v1 where child_id=b.id
  ) k join tw_identity.data_submissions s on s.id=k.other and s.org_id=r.org_id and s.group_id=r.group_id
    and s.applicant_id=r.applicant_id and s.status='submitted'
 ), permitted as materialized (
  select s.*,tw_identity.stage_access_v1(s,who) as permission from family b
  join tw_identity.data_submissions s on s.id=b.id
 )
 select jsonb_agg(case when s.permission=0 then jsonb_build_object('access','none')
  else jsonb_build_object('access',case when s.permission=1 or who=s.applicant_id then 'read' else 'process' end,
   'id',s.id,'title',coalesce(f->>'title','Application'),
   'state',case when s.interactive_state ? 'request' then 'needs_corrections' else coalesce(c.state,'received') end)
  end order by s.created_at,s.id)
 from permitted s
 left join tw_identity.data_case_workflow c on c.submission_id=s.id
 left join tw_identity.intake_rule_versions v on v.org_id=s.org_id and v.group_id=s.group_id and v.version=s.rule_version
 left join lateral jsonb_array_elements(v.interactive_definition->'forms') f on f->>'id'=s.interactive_state->'path'->>-1
$$;
revoke all on function tw_identity.stage_access_v1(tw_identity.data_submissions,uuid),
 tw_identity.review_steps_v1(tw_identity.data_submissions,uuid) from public,anon,authenticated,service_role;

-- Fail atomically on a changed predecessor. Keep each existing grant and search path.
create function pg_temp.restrict_stage(n text,old_text text,new_text text) returns void language plpgsql as $$
declare src text;
begin
 select pg_get_functiondef(oid) into strict src from pg_proc
 where pronamespace=case when n like 'user_%' then 'tw_attachment_http_private'::regnamespace else 'tw_identity'::regnamespace end and proname=n;
 if cardinality(string_to_array(src,old_text))<>2 then raise exception 'Review predecessor %',n;end if;
 execute replace(src,old_text,new_text);
end $$;
select pg_temp.restrict_stage('database_quota_scope_v1',$old$'group_takeover_v1','group_pool_v1'$old$,$new$'stage_limits_v1','group_takeover_v1','group_pool_v1'$new$);
select pg_temp.restrict_stage('account_database_quota_v1',$old$'group_takeover_v1','group_pool_v1'$old$,$new$'stage_limits_v1','group_takeover_v1','group_pool_v1'$new$);
select pg_temp.restrict_stage('data_staff_list',$old$where r.org_id=p_org and r.status='submitted'$old$,$new$where r.org_id=p_org and r.status='submitted' and tw_identity.stage_access_v1(r,a)>0$new$);
select pg_temp.restrict_stage('data_staff_detail',$old$if not found then$old$,$new$if not found or tw_identity.stage_access_v1(r,a)=0 then$new$);
select pg_temp.restrict_stage('data_staff_detail',$old$if g.status<>'archived'$old$,$new$if tw_identity.stage_access_v1(r,a)=2 and g.status<>'archived'$new$);
select pg_temp.restrict_stage('decision_permitted_v1',$old$if p is null then$old$,$new$if tw_identity.stage_access_v1(r,a)<>2 then return false;end if;
 if p is null then$new$);
select pg_temp.restrict_stage('decision_permitted_v1',$old$and tw_identity.member_of(r.org_id,k.principal_id)$old$,$new$and tw_identity.member_of(r.org_id,k.principal_id) and tw_identity.stage_access_v1(r,k.principal_id)=2$new$);
select pg_temp.restrict_stage('flow_command_v1',$old$'documents','requestedFiles']$old$,$new$'documents','requestedFiles','staffWorkspace']$new$);
select pg_temp.restrict_stage('flow_command_v1',$old$can_request:=coalesce(($old$,$new$can_request:=tw_identity.stage_access_v1(r,a)=2 and coalesce(($new$);
select pg_temp.restrict_stage('flow_command_v1',$old$ if p_input->'documents'='true'::jsonb and (r.applicant_id=a or can_request or progress ? 'request') then$old$,$new$ if p_input->'staffWorkspace'='true'::jsonb and cmd='read' and r.status='submitted' and r.applicant_id<>a then
  progress:=progress||jsonb_build_object('steps',tw_identity.review_steps_v1(r,a));
 end if;
 if p_input->'documents'='true'::jsonb and (r.applicant_id=a or can_request or progress ? 'request' or p_input->'staffWorkspace'='true'::jsonb) then$new$);
select pg_temp.restrict_stage('case_activity_v1',$old$if child.status in ('submitted','draft') then$old$,$new$if child.status in ('submitted','draft') and (mine or tw_identity.stage_access_v1(child,a)>0) then$new$);
select pg_temp.restrict_stage('case_activity_v1',$old$ if cmd='send' then$old$,$new$ if not mine then
  allowed:=allowed and tw_identity.stage_access_v1(r,a)=2;
  app_ids:=array(select s.id from tw_identity.data_submissions s where s.id=any(app_ids) and tw_identity.stage_access_v1(s,a)>0);
  if not (newest=any(app_ids)) then newest:=null;end if;
 end if;
 if cmd='send' then$new$);
select pg_temp.restrict_stage('attachment_read_scope',$old$if role_name is null or$old$,$new$if tw_identity.stage_access_v1(r,a)=0 or role_name is null or$new$);
select pg_temp.restrict_stage('released_output_scope',$old$if role_name is null or$old$,$new$if tw_identity.stage_access_v1(s,a)=0 or role_name is null or$new$);
select pg_temp.restrict_stage('staff_output_status',$old$tw_identity.data_staff_role(s.org_id,s.group_id,a);$old$,$new$tw_identity.data_staff_role(s.org_id,s.group_id,a);
 if tw_identity.stage_access_v1(s,a)<>2 then raise exception 'Stage processing denied' using errcode='42501';end if;$new$);
select pg_temp.restrict_stage('staff_output_readiness',$old$tw_identity.data_staff_role(s.org_id,s.group_id,a);$old$,$new$tw_identity.data_staff_role(s.org_id,s.group_id,a);
 if tw_identity.stage_access_v1(s,a)<>2 then raise exception 'Stage processing denied' using errcode='42501';end if;$new$);
select pg_temp.restrict_stage('output_case_context',$old$tw_identity.data_staff_role(r.org_id,r.group_id,a);$old$,$new$tw_identity.data_staff_role(r.org_id,r.group_id,a);
 if tw_identity.stage_access_v1(r,a)<>2 then raise exception 'Stage processing denied' using errcode='42501';end if;$new$);
select pg_temp.restrict_stage('service_staff_output_command',$old$tw_identity.data_staff_role(s.org_id,s.group_id,a);$old$,$new$tw_identity.data_staff_role(s.org_id,s.group_id,a);
 if tw_identity.stage_access_v1(s,a)<>2 then raise exception 'Stage processing denied' using errcode='42501';end if;$new$);
select pg_temp.restrict_stage('request_output_cleanup',$old$tw_identity.data_staff_role(s.org_id,s.group_id,a);$old$,$new$tw_identity.data_staff_role(s.org_id,s.group_id,a);
 if tw_identity.stage_access_v1(s,a)<>2 then raise exception 'Stage processing denied' using errcode='42501';end if;$new$);
select pg_temp.restrict_stage('user_resolve_scope',$old$s.status='submitted' AND coalesce$old$,$new$s.status='submitted' AND tw_identity.stage_access_v1(s,a)>0 AND coalesce$new$);
select pg_temp.restrict_stage('user_inspection_job_v4',$old$IF j.operator_id IS DISTINCT FROM who$old$,$new$IF tw_identity.stage_access_v1(s,who)<>2 OR j.operator_id IS DISTINCT FROM who$new$);
select pg_temp.restrict_stage('group_dashboard_v1',$old$'publish','takeover'$old$,$new$'publish','takeover','stage_access'$new$);
select pg_temp.restrict_stage('group_dashboard_v1',$old$if cmd='takeover' then$old$,$new$if cmd='stage_access' then
  target:=(p_input->>'handler')::uuid;
  if role_name is distinct from 'Owner' or target is null or target=a or not tw_identity.member_of(o,target)
   or not exists(select from tw_identity.group_grants k where k.org_id=o and k.group_id=g and k.principal_id=target and k.preset<>'Owner')
   or coalesce(p_input->>'permission','') not in ('inherit','read','none')
   or not exists(select from tw_identity.intake_rule_versions v, lateral jsonb_array_elements(v.interactive_definition->'forms') f
    where v.org_id=o and v.group_id=g and v.version=(p_input->>'version')::int and f->>'stage'=p_input->>'stage')
   then raise exception 'Stage change denied' using errcode='42501';end if;
  if p_input->>'permission'='inherit' then
   delete from tw_identity.stage_limits_v1 where org_id=o and group_id=g and principal_id=target and stage_id=(p_input->>'stage')::uuid;
  else
   insert into tw_identity.stage_limits_v1 values(o,g,target,(p_input->>'stage')::uuid,p_input->>'permission')
   on conflict(org_id,group_id,principal_id,stage_id) do update set permission=excluded.permission;
  end if;
  update tw_identity.groups set revision=revision+1 where org_id=o and id=g returning revision into rev;
  insert into tw_identity.audit(actor_id,org_id,target_id,subject_principal_id,event,group_revision)
   values(a,o,g,target,'group_stage_'||(p_input->>'permission'),rev);
 elsif cmd='takeover' then$new$);
select pg_temp.restrict_stage('group_dashboard_v1',$old$select * into job from$old$,$new$if tw_identity.stage_access_v1(s,a)<>2 then raise exception 'Assignment denied' using errcode='42501';end if;
  select * into job from$new$);
select pg_temp.restrict_stage('group_dashboard_v1',$old$or tw_identity.data_staff_role(o,g,target) not in$old$,$new$or tw_identity.stage_access_v1(s,target)<>2 or tw_identity.data_staff_role(o,g,target) not in$new$);
select pg_temp.restrict_stage('group_dashboard_v1',$old$d.status='submitted'),$old$,$new$d.status='submitted' and tw_identity.stage_access_v1(d,a)>0),$new$);
select pg_temp.restrict_stage('group_dashboard_v1',$old$select * from tw_identity.data_submissions where group_id=g and org_id=o and status='submitted'$old$,$new$select rec.*,tw_identity.stage_access_v1(rec,a)<2 as is_read_only from tw_identity.data_submissions rec where group_id=g and org_id=o and status='submitted' and tw_identity.stage_access_v1(rec,a)>0$new$);
select pg_temp.restrict_stage('group_dashboard_v1',$old$'mine',v.applicant_id=a$old$,$new$'readOnly',v.is_read_only,'mine',v.applicant_id=a$new$);
select pg_temp.restrict_stage('group_dashboard_v1',$old$d.id=x.target_id and d.group_id=g and d.org_id=o$old$,$new$d.id=x.target_id and d.group_id=g and d.org_id=o and tw_identity.stage_access_v1(d,a)>0$new$);
select pg_temp.restrict_stage('group_dashboard_v1',$old$'definition',v.interactive_definition,'fields'$old$,$new$'definition',v.interactive_definition,
     'stageLimits',case when role_name='Owner' then coalesce((select jsonb_agg(jsonb_build_object('staff',l.principal_id,'stage',l.stage_id,'permission',l.permission))
      from tw_identity.stage_limits_v1 l where l.org_id=o and l.group_id=g and exists(
       select from jsonb_array_elements(v.interactive_definition->'forms') f where f->>'stage'=l.stage_id::text)),'[]'::jsonb) else '[]'::jsonb end,'fields'$new$);
