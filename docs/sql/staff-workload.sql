-- After stage-deadlines.sql. Existing manual assignments keep their original ownership.
set local lock_timeout='4s';
create table tw_identity.group_routing_v1(
 org_id uuid not null,group_id uuid not null,enabled boolean not null,roster jsonb not null,
 configured_by uuid not null,primary key(org_id,group_id),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
create table tw_identity.staff_cover_v1(
 org_id uuid not null,group_id uuid not null,staff uuid not null,backup uuid not null,
 starts date not null,ends date not null,created_at timestamptz not null default clock_timestamp(),
 created_by uuid not null,check(staff<>backup and ends>=starts),primary key(org_id,group_id,staff),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
alter table tw_identity.task_history_v1 add column routing text check(routing in ('auto','balance'));
alter table tw_identity.group_routing_v1 enable row level security;
alter table tw_identity.staff_cover_v1 enable row level security;
revoke all on tw_identity.group_routing_v1,tw_identity.staff_cover_v1 from public,anon,authenticated,service_role;

create function tw_identity.work_date_v1() returns date language sql stable set search_path='' as $$
 select (statement_timestamp() at time zone 'Asia/Manila')::date
$$;
create function tw_identity.routing_member_v1(o uuid,g uuid,who uuid) returns boolean
 language sql stable set search_path='' as $$
 select exists(select from tw_identity.group_grants k
  join tw_identity.groups gr on gr.org_id=o and gr.id=g
  join tw_identity.principals u on u.id=k.principal_id and u.state='active'
  where k.org_id=o and k.group_id=g and k.principal_id=who
   and k.preset in ('Owner','Manager','Processor','Approver') and (k.preset='Owner')=(gr.owner_id=who)
   and gr.status<>'archived' and tw_identity.member_of(o,who))
$$;

-- Coverage is evaluated on every read. No access grant or permanent assignment is changed.
create function tw_identity.active_cover_v1(s tw_identity.data_submissions,person uuid)
 returns setof tw_identity.staff_cover_v1 language sql stable strict rows 1 set search_path='' as $$
 select d.* from tw_identity.staff_cover_v1 d
 where d.org_id=s.org_id and d.group_id=s.group_id and d.staff=person
  and tw_identity.work_date_v1() between d.starts and d.ends
  and s.applicant_id not in (d.staff,d.backup)
  and tw_identity.routing_member_v1(s.org_id,s.group_id,d.staff)
  and tw_identity.routing_member_v1(s.org_id,s.group_id,d.backup)
  and tw_identity.stage_access_v1(s,d.staff)=2 and tw_identity.stage_access_v1(s,d.backup)=2
  and (tw_identity.awaiting_update_v1(s) or coalesce(s.interactive_state ? 'request',false)
   or exists(select from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state='in_review')
   or tw_identity.decision_permitted_v1(s,d.backup,'start_review'))
$$;

create function tw_identity.routing_settings_v1(o uuid,g uuid,a uuid,p jsonb) returns void
 language plpgsql set search_path='' as $$
declare roster_data jsonb:=p->'roster';selected uuid:=(p->>'staff')::uuid;cover uuid:=(p->>'backup')::uuid;
 first_day date:=(p->>'starts')::date;last_day date:=(p->>'ends')::date;today date:=tw_identity.work_date_v1();
begin
 if p->>'action'='routing' then
  if jsonb_typeof(p->'enabled') is distinct from 'boolean' or jsonb_typeof(roster_data) is distinct from 'array'
   or jsonb_array_length(roster_data)>200 or (p->'enabled'='true' and jsonb_array_length(roster_data)=0)
   or exists(select from jsonb_array_elements(roster_data) x where jsonb_typeof(x)<>'object'
    or x-array['id','capacity']<>'{}' or jsonb_typeof(x->'capacity') is distinct from 'number'
    or (x->>'capacity') !~ '^[1-9][0-9]{0,2}$' or not tw_identity.routing_member_v1(o,g,(x->>'id')::uuid))
   or (select count(distinct (x->>'id')::uuid) from jsonb_array_elements(roster_data) x)<>jsonb_array_length(roster_data)
   then raise exception 'Check staff and capacity' using errcode='22023';end if;
  insert into tw_identity.group_routing_v1 values(o,g,(p->>'enabled')::boolean,
   coalesce((select jsonb_agg(jsonb_build_object('id',(x->>'id')::uuid,'capacity',(x->>'capacity')::int) order by x->>'id')
    from jsonb_array_elements(roster_data) x),'[]'),a)
  on conflict(org_id,group_id) do update set enabled=excluded.enabled,roster=excluded.roster,configured_by=a;
 elsif p->>'action'='end_cover' then
  delete from tw_identity.staff_cover_v1 where org_id=o and group_id=g and staff=selected and backup=cover;
  if not found then raise exception 'Coverage changed' using errcode='40001';end if;
 else
  if selected is null or cover is null or selected=cover or first_day is null or last_day is null
   or (p->>'starts') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or (p->>'ends') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   or first_day<today or last_day<first_day or last_day-first_day>365
   or not tw_identity.routing_member_v1(o,g,selected) or not tw_identity.routing_member_v1(o,g,cover)
   or exists(select from tw_identity.staff_cover_v1 d where d.org_id=o and d.group_id=g and d.ends>=today
    and (d.staff=selected or ((d.backup=selected or d.staff=cover) and first_day<=d.ends and last_day>=d.starts)))
   then raise exception 'Check coverage dates and members' using errcode='22023';end if;
  insert into tw_identity.staff_cover_v1(org_id,group_id,staff,backup,starts,ends,created_by)
   values(o,g,selected,cover,first_day,last_day,a)
   on conflict(org_id,group_id,staff) do update set backup=cover,starts=first_day,ends=last_day,created_at=clock_timestamp(),created_by=a;
 end if;
end $$;

-- Count all pending work, including manual assignments and corrections. Do not
-- expose totals from access-restricted receipts to a manager in the queue.
create function tw_identity.routing_load_v1(o uuid,g uuid) returns jsonb language sql stable set search_path='' as $$
 select coalesce(jsonb_object_agg(person,n),'{}') from (
  select coalesce(d.backup,j.handler) person,count(*) n from tw_identity.group_assignments_v1 j
  join tw_identity.data_submissions s on s.id=j.submission_id and s.org_id=o and s.group_id=g
  left join tw_identity.data_case_workflow w on w.submission_id=s.id
  left join lateral tw_identity.active_cover_v1(s,j.handler) d on true
  where j.org_id=o and j.group_id=g and s.status='submitted' and coalesce(w.state,'received') in ('received','in_review')
   and not exists(select from tw_identity.data_submissions r where r.replaces_id=s.id and r.status='submitted')
  group by 1
 ) loads
$$;

-- A single candidate selector serves incoming receipts and the balance preview.
-- Compare the proportion of occupied slots. Break ties by last assignment and ID.
create function tw_identity.route_to_v1(s tw_identity.data_submissions,roster_data jsonb,counts jsonb,prior uuid)
 returns uuid language sql stable set search_path='' as $$
 with available as materialized (
  select x.id,x.capacity,coalesce((counts->>x.id::text)::int,0) n
  from jsonb_to_recordset(roster_data) x(id uuid,capacity int)
  where x.id<>s.applicant_id and x.id is distinct from prior
   and coalesce((counts->>x.id::text)::int,0)<x.capacity
   and not exists(select from tw_identity.staff_cover_v1 d where d.org_id=s.org_id and d.group_id=s.group_id
     and d.staff=x.id and tw_identity.work_date_v1() between d.starts and d.ends)
   and tw_identity.routing_member_v1(s.org_id,s.group_id,x.id)
   and tw_identity.stage_access_v1(s,x.id)=2
 ), eligible as (
  select * from available t where tw_identity.decision_permitted_v1(s,t.id,'start_review')
   and (prior is null or not exists(select from jsonb_to_recordset(roster_data) old(id uuid,capacity int) where old.id=prior
    and coalesce((counts->>prior::text)::int,0)*t.capacity <= (t.n+1)*old.capacity))
 )
 select e.id from eligible e order by e.n::numeric/e.capacity,
  (select max(j.assigned_at) from tw_identity.group_assignments_v1 j where j.org_id=s.org_id and j.group_id=s.group_id
   and j.handler=e.id) nulls first,e.id limit 1
$$;
create index assignment_load_by_group_v1 on tw_identity.group_assignments_v1(org_id,group_id,handler,assigned_at desc);

create function tw_identity.route_write_v1(o uuid,g uuid,sid uuid,prior uuid,seq int,recipient uuid,author uuid,source text)
 returns void language plpgsql set search_path='' as $$
begin
 if seq=0 then
  insert into tw_identity.group_assignments_v1 values(o,g,sid,recipient,clock_timestamp(),1);
 else
  update tw_identity.group_assignments_v1 set handler=recipient,sequence_no=seq+1,assigned_at=clock_timestamp()
   where submission_id=sid and org_id=o and group_id=g and handler=prior and sequence_no=seq;
  if not found then raise exception 'Refresh assignments' using errcode='40001';end if;
 end if;
 insert into tw_identity.task_history_v1(org_id,group_id,submission_id,sequence_no,actor_id,previous_id,handler,reason,routing)
 values(o,g,sid,seq+1,author,prior,recipient,
  case when source='auto' then 'Automatic assignment' else 'Workload balancing' end,source);
end $$;

create function tw_identity.route_submission_v1() returns trigger language plpgsql security definer set search_path='' as $$
declare cfg tw_identity.group_routing_v1%rowtype;recipient uuid;
begin
 if tg_table_schema<>'tw_identity' or tg_table_name<>'data_submissions' then raise exception 'Invalid trigger';end if;
 if new.status<>'submitted' or (tg_op='UPDATE' and old.status='submitted') then return null;end if;
 if not exists(select from tw_identity.group_routing_v1 where org_id=new.org_id and group_id=new.group_id and enabled) then return null;end if;
 -- The same group lock serializes routing, configuration and manual reassignment.
 perform 1 from tw_identity.groups where org_id=new.org_id and id=new.group_id and status='active' for update;
 if not found then return null;end if;
 select * into cfg from tw_identity.group_routing_v1 where org_id=new.org_id and group_id=new.group_id and enabled;
 if not found or exists(select from tw_identity.group_assignments_v1 where submission_id=new.id)
  or exists(select from tw_identity.data_case_workflow where submission_id=new.id and state<>'received')
  or tw_identity.awaiting_update_v1(new) or coalesce(new.interactive_state ? 'request',false)
  or not exists(select from tw_billing_private.annual_term_v1(new.org_id)) then return null;end if;
 recipient:=tw_identity.route_to_v1(new,cfg.roster,tw_identity.routing_load_v1(new.org_id,new.group_id),null);
 if recipient is not null then
  perform tw_identity.route_write_v1(new.org_id,new.group_id,new.id,null,0,recipient,cfg.configured_by,'auto');
 end if;
 return null;
exception when others then
 -- Roll back only the optional routing work. A submitted receipt stays available for manual assignment.
 raise warning 'Automatic routing skipped (%)',sqlstate;
 return null;
end $$;
create trigger zzzz_route_submission after insert or update of status on tw_identity.data_submissions
 for each row when(new.status='submitted') execute function tw_identity.route_submission_v1();

-- The preview simulates changes to the same load map used by incoming submissions.
-- A manual assignment or a review already underway is never moved.
create function tw_identity.balance_plan_v1(o uuid,g uuid,a uuid)
 returns jsonb language plpgsql stable set search_path='' as $$
declare roster_data jsonb;counts jsonb;item record;recipient uuid;changes jsonb:='[]';key_id text;
begin
 select roster into roster_data from tw_identity.group_routing_v1 where org_id=o and group_id=g;
 if coalesce(jsonb_array_length(roster_data),0)=0 then return changes;end if;
 counts:=tw_identity.routing_load_v1(o,g);
 for item in
  select s as rec,j.handler,coalesce(j.sequence_no,0) as seq from tw_identity.data_submissions s
  left join tw_identity.group_assignments_v1 j on j.submission_id=s.id
  left join tw_identity.task_history_v1 h on h.submission_id=s.id and h.sequence_no=j.sequence_no
  left join tw_identity.data_case_workflow w on w.submission_id=s.id
  where s.org_id=o and s.group_id=g and s.status='submitted' and coalesce(w.state,'received')='received'
   and s.applicant_id<>a and tw_identity.stage_access_v1(s,a)=2
   and (j.handler is null or (h.routing in ('auto','balance') and not exists(select from tw_identity.active_cover_v1(s,j.handler))))
   and not tw_identity.awaiting_update_v1(s) and not coalesce(s.interactive_state ? 'request',false)
   and not exists(select from tw_identity.data_submissions u where u.replaces_id=s.id and u.status='submitted')
  order by j.handler is not null,s.submitted_at,s.id
 loop
  recipient:=tw_identity.route_to_v1(item.rec,roster_data,counts,item.handler);
  if recipient is null then continue;end if;
  changes:=changes||jsonb_build_array(jsonb_build_object('id',(item.rec).id,'receipt',(item.rec).receipt_id,
    'revision',(item.rec).revision,'sequence',item.seq,'from',item.handler,'to',recipient));
  if item.handler is not null then
   key_id:=item.handler::text;
   counts:=counts||jsonb_build_object(key_id,(counts->>key_id)::int-1);
  end if;
  key_id:=recipient::text;
  counts:=counts||jsonb_build_object(key_id,coalesce((counts->>key_id)::int,0)+1);
  exit when jsonb_array_length(changes)>=20;
 end loop;
 return changes;
end $$;

create function tw_identity.apply_balance_v1(o uuid,g uuid,a uuid,expected jsonb)
 returns void language plpgsql set search_path='' as $$
declare plan jsonb;item jsonb;
begin
 if jsonb_typeof(expected) is distinct from 'array' or jsonb_array_length(expected) not between 1 and 20
  then raise exception 'Review proposed changes' using errcode='22023';end if;
 plan:=tw_identity.balance_plan_v1(o,g,a);
 if plan is distinct from expected then raise exception 'Refresh workload' using errcode='40001';end if;
 perform 1 from tw_identity.data_submissions s where s.org_id=o and s.group_id=g and s.id in
  (select (x->>'id')::uuid from jsonb_array_elements(plan) x) order by s.id for update;
 plan:=tw_identity.balance_plan_v1(o,g,a);
 if plan is distinct from expected then raise exception 'Refresh workload' using errcode='40001';end if;
 for item in select jsonb_array_elements(plan) loop
  perform tw_identity.route_write_v1(o,g,(item->>'id')::uuid,(item->>'from')::uuid,
    (item->>'sequence')::int,(item->>'to')::uuid,a,'balance');
 end loop;
end $$;
revoke all on function tw_identity.work_date_v1(),tw_identity.routing_member_v1(uuid,uuid,uuid),
 tw_identity.active_cover_v1(tw_identity.data_submissions,uuid),tw_identity.routing_settings_v1(uuid,uuid,uuid,jsonb),
 tw_identity.routing_load_v1(uuid,uuid),tw_identity.route_to_v1(tw_identity.data_submissions,jsonb,jsonb,uuid),
 tw_identity.route_write_v1(uuid,uuid,uuid,uuid,int,uuid,uuid,text),tw_identity.route_submission_v1(),
 tw_identity.balance_plan_v1(uuid,uuid,uuid),tw_identity.apply_balance_v1(uuid,uuid,uuid,jsonb)
 from public,anon,authenticated,service_role;

create function pg_temp.add_workload(n text,needle text,replacement text) returns void language plpgsql as $$
declare original text;
begin
 select pg_get_functiondef(oid) into strict original from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(original,needle))<>2 then raise exception 'Check workload integration in %: %',n,needle;end if;
 execute replace(original,needle,replacement);
end $$;
select pg_temp.add_workload('group_dashboard_v1',$old$coalesce(tw_identity.takeover_ready_v1(v.id,delay_minutes),false)$old$,$new$(coalesce(tw_identity.takeover_ready_v1(v.id,delay_minutes),false)
      and not exists(select from tw_identity.data_submissions src cross join lateral tw_identity.active_cover_v1(src,j.handler) where src.id=v.id))$new$);
select pg_temp.add_workload('notice_feed_v1',$old$left join tw_identity.output_receipts ack$old$,$new$left join lateral tw_identity.active_cover_v1(s,j.handler) coverage on coalesce(w.state,'received') in ('received','in_review')
  left join tw_identity.output_receipts ack$new$);
select pg_temp.add_workload('database_quota_scope_v1',$old$'stage_deadlines_v1','queue_titles_v1'$old$,$new$'group_routing_v1','staff_cover_v1','stage_deadlines_v1','queue_titles_v1'$new$);
select pg_temp.add_workload('account_database_quota_v1',$old$'stage_deadlines_v1','queue_titles_v1'$old$,$new$'group_routing_v1','staff_cover_v1','stage_deadlines_v1','queue_titles_v1'$new$);
select pg_temp.add_workload('group_dashboard_v1',$old$'queue_title','deadlines')$old$,$new$'queue_title','deadlines','routing','cover','end_cover','balance')$new$);
select pg_temp.add_workload('group_dashboard_v1',$old$ if cmd='deadlines' then$old$,$new$ if cmd in ('routing','cover','end_cover','balance') then
  if manager is not true then raise exception 'Manager required' using errcode='42501';end if;
  if cmd='balance' then
   perform tw_identity.apply_balance_v1(o,g,a,p_input->'moves');
  else
   perform tw_identity.routing_settings_v1(o,g,a,p_input);
  end if;
  update tw_identity.groups set revision=revision+1 where org_id=o and id=g returning revision into rev;
  insert into tw_identity.audit(actor_id,org_id,target_id,subject_principal_id,event,group_revision)
   values(a,o,g,case when cmd in ('cover','end_cover') then (p_input->>'staff')::uuid end,case cmd when 'balance' then 'group_workload_balanced'
    when 'cover' then 'group_coverage_scheduled' when 'end_cover' then 'group_coverage_ended'
    else 'group_routing_updated' end,rev);
 elsif cmd='deadlines' then$new$);
select pg_temp.add_workload('group_dashboard_v1',$old$  if role_name not in ('Owner','Manager','Processor','Approver') or s.applicant_id in (a,target)$old$,$new$  if not manager and exists(select from tw_identity.active_cover_v1(s,job.handler)) then
   raise exception 'Temporary coverage active' using errcode='42501';end if;
  if role_name not in ('Owner','Manager','Processor','Approver') or s.applicant_id in (a,target)$new$);
select pg_temp.add_workload('queue_page_v1',$old$j.handler,coalesce(j.sequence_no,0) as seq$old$,$new$j.handler,d.backup,d.ends as cover_ends,coalesce(d.backup,j.handler) as effective,
   h.routing,coalesce(j.sequence_no,0) as seq$new$);
select pg_temp.add_workload('queue_page_v1',$old$coalesce(j.handler<>a and z.access_level=2$old$,$new$coalesce(d.backup is null and j.handler<>a and z.access_level=2$new$);
select pg_temp.add_workload('queue_page_v1',$old$left join tw_identity.group_assignments_v1 j on j.submission_id=s.id$old$,$new$left join tw_identity.group_assignments_v1 j on j.submission_id=s.id
  left join tw_identity.task_history_v1 h on h.submission_id=s.id and h.sequence_no=j.sequence_no
  left join lateral tw_identity.active_cover_v1(s,j.handler) d on coalesce(w.state,'received') in ('received','in_review')
   and not exists(select from tw_identity.data_submissions superseding where superseding.replaces_id=s.id and superseding.status='submitted')$new$);
select pg_temp.add_workload('queue_page_v1',$old$x.handler=person$old$,$new$x.effective=person$new$);
select pg_temp.add_workload('queue_page_v1',$old$when 'mine' then handler=a$old$,$new$when 'mine' then effective=a$new$);
select pg_temp.add_workload('queue_page_v1',$old$filter(where handler=a$old$,$new$filter(where effective=a$new$);
select pg_temp.add_workload('queue_page_v1',$old$select handler,count(*) n from visible where pending and handler is not null group by handler$old$,$new$select effective as handler,count(*) n from visible where pending and effective is not null group by effective$new$);
select pg_temp.add_workload('queue_page_v1',$old$'assignedToMe',coalesce(x.handler=a,false)$old$,$new$'cover',x.backup,'coverEnds',x.cover_ends,'routing',x.routing,'assignedToMe',coalesce(x.effective=a,false)$new$);
select pg_temp.add_workload('queue_page_v1',$old$ if one_id is null and owner_access$old$,$new$ if one_id is null and manager then
  result:=result||jsonb_build_object('workload',jsonb_build_object(
   'today',tw_identity.work_date_v1(),
   'enabled',coalesce((select enabled from tw_identity.group_routing_v1 where org_id=o and group_id=g),false),
   'roster',coalesce((select roster from tw_identity.group_routing_v1 where org_id=o and group_id=g),'[]'),
   'cover',coalesce((select jsonb_agg(jsonb_build_object('staff',d.staff,'backup',d.backup,'starts',d.starts,'ends',d.ends)
     order by d.starts,d.staff) from tw_identity.staff_cover_v1 d where d.org_id=o and d.group_id=g and d.ends>=tw_identity.work_date_v1()),'[]'),
   'preview',case when p->'balance'='true' then tw_identity.balance_plan_v1(o,g,a) end));
 end if;
 if one_id is null and owner_access$new$);
select pg_temp.add_workload('queue_page_v1',$old$and (manager or assignee=a$old$,$new$and (manager or (result->'cases'->0->>'cover') is null)
    and (manager or assignee=a$new$);
select pg_temp.add_workload('queue_page_v1',$old$'actor',h.actor_id,'from'$old$,$new$'routing',h.routing,'actor',h.actor_id,'from'$new$);
select pg_temp.add_workload('notice_feed_v1',$old$w.closed_at,j.handler,j.assigned_at,j.sequence_no$old$,$new$w.closed_at,coalesce(coverage.backup,j.handler) as handler,
   case when coverage.backup is null then j.assigned_at else greatest(j.assigned_at,coverage.created_at,coverage.starts::timestamp at time zone 'Asia/Manila') end as assigned_at,
   coverage.created_at as covering,j.sequence_no$new$);
select pg_temp.add_workload('notice_feed_v1',$old$(j.handler is null or j.handler=a)$old$,$new$(j.handler is null or coalesce(coverage.backup,j.handler)=a)$new$);
select pg_temp.add_workload('notice_feed_v1',$old$select c.assigned_at,'assignments','assigned',c.sequence_no::text,null,null$old$,$new$select c.assigned_at,'assignments',case when c.covering is null then 'assigned' else 'delegated' end,
    c.sequence_no::text||coalesce(extract(epoch from c.covering)::text,''),null,null$new$);
select pg_temp.add_workload('notice_feed_v1',$old$'resubmitted','assigned','corrected'$old$,$new$'resubmitted','assigned','delegated','corrected'$new$);
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.group_routing_v1
 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.group_routing_v1
 for each statement execute function tw_identity.deny_unmetered_database_truncate_v1();
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.staff_cover_v1
 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.staff_cover_v1
 for each statement execute function tw_identity.deny_unmetered_database_truncate_v1();
notify pgrst,'reload schema';
