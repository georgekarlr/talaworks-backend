-- After staff-workload.sql. Share the same submission-time rule and correction calendar
-- for live targets and the comparison against a recorded decision date.
set local lock_timeout='4s';
create function tw_identity.receipt_clock_v1(s tw_identity.data_submissions,include_decisions boolean)
 returns jsonb language plpgsql stable set search_path='' as $$
declare p jsonb; k text; due date; today date:=(statement_timestamp() at time zone 'Asia/Manila')::date;
 pauses datemultirange:='{}';waiting boolean;
begin
 if s.status<>'submitted' or s.submitted_at is null or
  not exists(select from tw_identity.stage_deadlines_v1 where org_id=s.org_id and group_id=s.group_id and effective_at<=s.submitted_at)
  then return null;end if;
 if (not include_decisions and exists(select from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state not in ('received','in_review')))
  or exists(select from tw_identity.data_submissions q where q.replaces_id=s.id and q.status='submitted') then return null;end if;
 select f->>'stage' into k from tw_identity.intake_rule_versions r,lateral jsonb_array_elements(r.interactive_definition->'forms') f
  where r.org_id=s.org_id and r.group_id=s.group_id and r.version=s.rule_version and f->>'id'=s.interactive_state->'path'->>-1;
 select rule into p from tw_identity.stage_deadlines_v1 where org_id=s.org_id and group_id=s.group_id
  and stage_key=coalesce(k,'default') and effective_at<=s.submitted_at order by effective_at desc limit 1;
 if p is null or (p->>'days')::int=0 then return null;end if;
 waiting:=coalesce(s.interactive_state ? 'request',false) or tw_identity.awaiting_update_v1(s);
 if (p->>'pause')::boolean then
  if waiting then return jsonb_build_object('state','paused');end if;
  select coalesce(range_agg(daterange(opened,greatest(opened,answered),'[)')),'{}') into pauses from (
    select audience,(sent_at at time zone 'Asia/Manila')::date opened,
     lead((sent_at at time zone 'Asia/Manila')::date) over(order by id) answered
    from tw_identity.case_messages_v1 where submission_id=s.id and audience in ('correction','corrected')
  ) history where audience='correction' and answered is not null;
 end if;
 due:=tw_identity.processing_due_v1((s.submitted_at at time zone 'Asia/Manila')::date,p,pauses);
 return jsonb_build_object('state',case when due<today then 'overdue' when due=today then 'today' else 'open' end,
  'date',due,'remaining',due-today,'reminder',due-(p->>'remind')::int,'escalation',due+(p->>'escalate')::int);
end $$;

create or replace function tw_identity.processing_clock_v1(s tw_identity.data_submissions)
 returns jsonb language sql stable set search_path='' as $$
 select tw_identity.receipt_clock_v1(s,false)
$$;

create function tw_identity.group_analytics_v1(o uuid,g uuid,a uuid,info jsonb,p jsonb)
 returns jsonb language plpgsql stable set search_path='' as $$
declare
 today date:=tw_identity.work_date_v1();
 date_from date:=(p->>'start')::date; date_to date:=(p->>'end')::date;
 first_instant timestamptz; after_last timestamptz; result jsonb;
 team boolean:=info->>'myRole' in ('Owner','Manager');
begin
 if coalesce(info->>'myRole','') not in ('Owner','Manager','Processor','Approver')
  or not tw_identity.routing_member_v1(o,g,a) then raise exception 'Analytics unavailable' using errcode='42501';end if;
 if (info->>'revision')::int is distinct from (p->>'groupRevision')::int then raise exception 'Refresh group' using errcode='40001';end if;
 if date_from is null or date_to is null or date_from>date_to or date_to>today or date_to-date_from>365
  or date_from<date '2000-01-01' or p->>'start'<>to_char(date_from,'YYYY-MM-DD') or p->>'end'<>to_char(date_to,'YYYY-MM-DD')
  or p-array['action','groupId','organizationId','groupRevision','start','end']<>'{}'
  then raise exception 'Invalid analytics period' using errcode='22023';end if;
 first_instant:=date_from::timestamp at time zone 'Asia/Manila';
 after_last:=(date_to+1)::timestamp at time zone 'Asia/Manila';

 with permitted as materialized (
  select s as rec,s.id,s.submitted_at,coalesce(f->>'stage','default') as stage_key,
    coalesce(nullif(f->>'title',''),'Application') as stage_title
  from tw_identity.data_submissions s
  left join tw_identity.intake_rule_versions v on v.org_id=o and v.group_id=g and v.version=s.rule_version
  left join lateral jsonb_array_elements(v.interactive_definition->'forms') f on f->>'id'=s.interactive_state->'path'->>-1
  where s.org_id=o and s.group_id=g and s.status='submitted' and s.submitted_at is not null
   and tw_identity.stage_access_v1(s,a)>0
 ), events as materialized (
  select e.submission_id,e.actor_id,e.state,e.created_at from tw_identity.data_case_events e
  join permitted b on b.id=e.submission_id
  where e.state in ('in_review','approved','rejected') and e.created_at<after_last
 ), assignments as (
  select h.submission_id,h.handler,h.changed_at from tw_identity.task_history_v1 h where h.org_id=o and h.group_id=g
  union all
  select j.submission_id,j.handler,j.assigned_at from tw_identity.group_assignments_v1 j
  where j.org_id=o and j.group_id=g and not exists(select from tw_identity.task_history_v1 h where h.submission_id=j.submission_id and h.sequence_no=j.sequence_no)
 ), facts as materialized (
  -- Count actions on the day they happened. A later handoff never rewrites the reviewer or decision maker.
  select b.id,'received'::text kind,null::uuid person,b.submitted_at at_time,null::numeric seconds,null::date target,false waiting
  from permitted b where team and b.submitted_at>=first_instant and b.submitted_at<after_last
  union all
  select b.id,'assigned',h.handler,h.changed_at,null,null,false from assignments h join permitted b on b.id=h.submission_id
  where (team or h.handler=a) and h.changed_at>=first_instant and h.changed_at<after_last
  union all
  select b.id,e.state,e.actor_id,e.created_at,
   case when e.state in ('approved','rejected') and e.created_at>=r.started then extract(epoch from e.created_at-r.started) end,
   case when e.state in ('approved','rejected') then (tw_identity.receipt_clock_v1(b.rec,true)->>'date')::date end,false
  from events e join permitted b on b.id=e.submission_id
  left join (select submission_id,min(created_at) started from events where state='in_review' group by submission_id) r on r.submission_id=b.id
  where e.created_at>=first_instant and (team or e.actor_id=a)
  union all
  -- Open work is a current snapshot independent of the historical filter.
  select b.id,'open',coalesce(d.backup,j.handler),null,null,(tw_identity.processing_clock_v1(b.rec)->>'date')::date,
   coalesce((b.rec).interactive_state ? 'request',false) or tw_identity.awaiting_update_v1(b.rec)
  from permitted b
  left join tw_identity.data_case_workflow w on w.submission_id=b.id
  left join tw_identity.group_assignments_v1 j on j.submission_id=b.id
  left join lateral tw_identity.active_cover_v1(b.rec,j.handler) d on true
  where coalesce(w.state,'received') in ('received','in_review') and (team or coalesce(d.backup,j.handler)=a)
   and not exists(select from tw_identity.data_submissions u where u.replaces_id=b.id and u.status='submitted')
 ), people as (
  select k.principal_id person,x.capacity,
   exists(select from tw_identity.staff_cover_v1 d where d.org_id=o and d.group_id=g and d.staff=k.principal_id and today between d.starts and d.ends) away
  from tw_identity.group_grants k
  left join tw_identity.group_routing_v1 cfg on cfg.org_id=o and cfg.group_id=g
  left join lateral jsonb_to_recordset(cfg.roster) x(id uuid,capacity int) on x.id=k.principal_id
  where k.org_id=o and k.group_id=g and (team or k.principal_id=a) and tw_identity.routing_member_v1(o,g,k.principal_id)
 ), rows as (
  select e.*,b.stage_key,b.stage_title,b.submitted_at,(e.at_time at time zone 'Asia/Manila')::date as day
  from facts e join permitted b on b.id=e.id
 ), totals as (
  select grouping(stage_key) gs,grouping(person) gp,stage_key,person,
   (array_agg(stage_title order by submitted_at desc,id) filter(where stage_title is not null))[1] title,
   count(*) filter(where kind='open') active,
   jsonb_build_object(
    'received',count(*) filter(where kind='received'),'assigned',count(*) filter(where kind='assigned'),
    'started',count(*) filter(where kind='in_review'),'approved',count(*) filter(where kind='approved'),
    'rejected',count(*) filter(where kind='rejected'),'timed',count(seconds),'seconds',round(avg(seconds)),
    'onTime',count(*) filter(where kind in ('approved','rejected') and day<=target),
    'late',count(*) filter(where kind in ('approved','rejected') and day>target),
    'active',count(*) filter(where kind='open'),'waiting',count(*) filter(where kind='open' and waiting),
    'overdue',count(*) filter(where kind='open' and target<today),
    'unassigned',count(*) filter(where kind='open' and person is null),
    'oldest',max(today-(submitted_at at time zone 'Asia/Manila')::date) filter(where kind='open')
   ) metrics
  from rows group by grouping sets ((),(stage_key),(person))
 ), daily as (
  select day,count(*) filter(where kind=case when team then 'received' else 'assigned' end) incoming,
   count(*) filter(where kind in ('approved','rejected')) decided
  from rows where day is not null group by day
 )
 select jsonb_build_object(
  'scope',case when team then 'group' else 'personal' end,'today',today,'start',date_from,'end',date_to,
  'summary',(select metrics from totals where gs=1 and gp=1),
  'daily',coalesce((select jsonb_agg(to_jsonb(d) order by day) from daily d),'[]'),
  'stages',coalesce((select jsonb_agg(jsonb_build_object('title',title,'metrics',metrics) order by active desc,title,stage_key) from totals where gs=0),'[]'),
  'staff',coalesce((select jsonb_agg(jsonb_build_object('id',m.person,'capacity',m.capacity,'away',m.away,'metrics',t.metrics)
    order by coalesce(t.active,0) desc,m.person) from people m left join totals t on t.gp=0 and t.person=m.person),'[]')
 ) into result;
 return jsonb_build_object('organizationId',o,'groupId',g,'revision',(info->>'revision')::int,'action','analytics','report',result);
end $$;
revoke all on function tw_identity.receipt_clock_v1(tw_identity.data_submissions,boolean),
 tw_identity.group_analytics_v1(uuid,uuid,uuid,jsonb,jsonb) from public,anon,authenticated,service_role;

do $migration$
declare body text; needle text:='return tw_identity.queue_page_v1(o,g,a,info,p_input);';
begin
 select pg_get_functiondef('tw_identity.group_dashboard_v1(jsonb)'::regprocedure) into body;
 if position(needle in body)=0 or position($q$'end_cover','balance')$q$ in body)=0 or position($q$if cmd='queue' then$q$ in body)=0
 then raise exception 'Check dashboard predecessor';end if;
 body:=replace(body,$q$'cover','end_cover','balance')$q$||chr(10)||' or octet_length',$q$'cover','end_cover','balance','analytics')$q$||chr(10)||' or octet_length');
 if position($q$'balance','analytics'$q$ in body)=0 then raise exception 'Check dashboard actions';end if;
 body:=replace(body,$q$if cmd='queue' then$q$,$q$if cmd in ('queue','analytics') then$q$);
 execute replace(body,needle,$q$if cmd='analytics' then return tw_identity.group_analytics_v1(o,g,a,info,p_input);end if;
  $q$||needle);
end $migration$;
