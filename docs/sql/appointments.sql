-- After group-analytics.sql. All dates and times exposed to the calendar are Manila local.
set local lock_timeout='4s';
create table tw_identity.appointment_rules_v1(
 org_id uuid not null,group_id uuid not null,stage_key text not null,
 effective_at timestamptz not null default clock_timestamp(),rule jsonb not null,
 primary key(org_id,group_id,stage_key,effective_at),
 foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
create table tw_identity.appointment_events_v1(
 org_id uuid not null,group_id uuid not null,submission_id uuid not null references tw_identity.data_submissions(id),
 seq int not null,actor_id uuid not null,request_id uuid not null,action text not null,
 slot timestamp not null,minutes int not null,state text not null,reason text,created_at timestamptz not null default clock_timestamp(),
 primary key(submission_id,seq),unique(actor_id,request_id),foreign key(org_id,group_id) references tw_identity.groups(org_id,id),
 check(state in ('proposed','scheduled','cancelled','attended','missed','completed','repeat')),
 check(minutes between 15 and 240 and seq>0 and length(reason)<=1000)
);
create index appointment_calendar_v1 on tw_identity.appointment_events_v1(org_id,group_id,slot);
alter table tw_identity.appointment_events_v1 enable row level security;
alter table tw_identity.appointment_rules_v1 enable row level security;
revoke all on tw_identity.appointment_events_v1,tw_identity.appointment_rules_v1 from public,anon,authenticated,service_role;

create function tw_identity.save_appointment_rule_v1(o uuid,g uuid,v int,k text,p jsonb)
 returns void language plpgsql set search_path='' as $$
begin
 if v is null or v is distinct from (select max(version) from tw_identity.intake_rule_versions where org_id=o and group_id=g)
  or not exists(select from tw_identity.deadline_stages_v1(o,g,v) t where t.stage_key=k)
  or jsonb_typeof(p) is distinct from 'object' then raise exception 'Check stage' using errcode='22023';end if;
 if p<>'{"kind":"off"}'::jsonb then
  if not p ?& array['kind','place','week','start','end','minutes','limit','closed','self','move','cancel','cutoff']
   or p-array['kind','place','week','start','end','minutes','limit','closed','self','move','cancel','cutoff']<>'{}'
   or coalesce(p->>'kind','') not in ('appointment','inspection')
   or jsonb_typeof(p->'place')<>'string' or length(btrim(p->>'place')) not between 1 and 180
   or exists(select from unnest(array['start','end','minutes','limit','cutoff']) x
     where jsonb_typeof(p->x)<>'number' or (p->>x)!~ '^[0-9]{1,4}$')
   or exists(select from unnest(array['self','move','cancel']) x where jsonb_typeof(p->x)<>'boolean')
   or (p->>'minutes')::int not between 15 and 240 or (p->>'limit')::int not between 1 and 96
   or (p->>'cutoff')::int not between 0 and 168 or (p->>'end')::int>1439
   or (p->>'start')::int+(p->>'minutes')::int>(p->>'end')::int
   or jsonb_typeof(p->'week')<>'array' or jsonb_array_length(p->'week') not between 1 and 7
   or exists(select from jsonb_array_elements(p->'week') x where x::text!~'^[1-7]$')
   or jsonb_typeof(p->'closed')<>'array' or jsonb_array_length(p->'closed')>100
   or exists(select from jsonb_array_elements_text(p->'closed') d where d is null or d!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or d<>to_char(d::date,'YYYY-MM-DD'))
   then raise exception 'Check calendar and limits' using errcode='22023';end if;
 end if;
 insert into tw_identity.appointment_rules_v1(org_id,group_id,stage_key,rule) values(o,g,k,p);
end $$;

create function tw_identity.appointment_rule_v1(s tw_identity.data_submissions) returns jsonb
 language plpgsql stable set search_path='' as $$
declare k text;r jsonb;
begin
 if s.status<>'submitted' or not exists(select from tw_identity.appointment_rules_v1 where org_id=s.org_id and group_id=s.group_id and effective_at<=s.submitted_at)
 then return null;end if;
 if tw_identity.outcome_for_v1(s)->>'role'='information' then return null;end if;
 select f->>'stage' into k from tw_identity.intake_rule_versions v,lateral jsonb_array_elements(v.interactive_definition->'forms') f
  where v.org_id=s.org_id and v.group_id=s.group_id and v.version=s.rule_version and f->>'id'=s.interactive_state->'path'->>-1;
 select rule into r from tw_identity.appointment_rules_v1 where org_id=s.org_id and group_id=s.group_id
  and stage_key=coalesce(k,'default') and effective_at<=s.submitted_at order by effective_at desc limit 1;
 return case when r->>'kind'<>'off' then r end;
end $$;

create function tw_identity.appointment_state_v1(e tw_identity.appointment_events_v1)
 returns text language sql stable set search_path='' as $$
 select case when e.state='proposed' and clock_timestamp()>=least(e.created_at+interval '24 hours',e.slot at time zone 'Asia/Manila')
  then 'expired' else coalesce(e.state,'needed') end
$$;

-- A group shares one calendar. Prior rules can have different durations, so
-- check actual intervals and the daily limit rather than just equal start times.
create function tw_identity.appointment_slots_v1(s tw_identity.data_submissions,p jsonb)
 returns table(slot timestamp) language sql stable set search_path='' as $$
 with occupied as materialized (
  select e.slot t,e.slot+e.minutes*interval '1 minute' until_time from tw_identity.appointment_events_v1 e
  join tw_identity.data_submissions r on r.id=e.submission_id
  left join tw_identity.data_case_workflow w on w.submission_id=r.id
  where e.org_id=s.org_id and e.group_id=s.group_id and e.submission_id<>s.id
   and e.slot>=tw_identity.work_date_v1() and e.slot<tw_identity.work_date_v1()+28
   and not exists(select from tw_identity.appointment_events_v1 later where later.submission_id=e.submission_id and later.seq>e.seq)
   and tw_identity.appointment_state_v1(e) in ('scheduled','attended','completed','proposed','missed','repeat')
   and (e.state not in ('scheduled','proposed') or (w.state='in_review' and not tw_identity.awaiting_update_v1(r)
     and not exists(select from tw_identity.data_submissions u where u.replaces_id=r.id and u.status='submitted')))
 ), available as (
  select tw_identity.work_date_v1()+i d from generate_series(0,27) i
 ), windows as (
  select d+m*interval '1 minute' t from available
  cross join generate_series((p->>'start')::int,(p->>'end')::int-(p->>'minutes')::int,(p->>'minutes')::int) m
  where (p->'week') @> to_jsonb(extract(isodow from d)::int) and not (p->'closed' ? to_char(d,'YYYY-MM-DD'))
   and (select count(*) from occupied o where o.t::date=d)<(p->>'limit')::int
 )
 select x.t from windows x where x.t>clock_timestamp() at time zone 'Asia/Manila'
  and not exists(select from occupied o where o.t<x.t+(p->>'minutes')::int*interval '1 minute' and o.until_time>x.t)
 order by x.t
$$;

create function tw_identity.appointment_view_v1(s tw_identity.data_submissions,a uuid,with_slots boolean)
 returns jsonb language plpgsql stable set search_path='' as $$
declare
 p jsonb:=tw_identity.appointment_rule_v1(s);e tw_identity.appointment_events_v1%rowtype;
 mine boolean:=a=s.applicant_id; editable boolean; live boolean; status text;flow text;
 actions text[]:='{}';timely boolean;now_local timestamp:=clock_timestamp() at time zone 'Asia/Manila';slots jsonb;
begin
 if p is null then return null;end if;
 if not mine and tw_identity.stage_access_v1(s,a)<1 then raise exception 'Access denied' using errcode='42501';end if;
 select * into e from tw_identity.appointment_events_v1 where submission_id=s.id order by seq desc limit 1;
 status:=tw_identity.appointment_state_v1(e);
 select state into flow from tw_identity.data_case_workflow where submission_id=s.id;
 live:=coalesce(flow='in_review' and not tw_identity.awaiting_update_v1(s)
  and not exists(select from tw_identity.data_submissions u where u.replaces_id=s.id and u.status='submitted')
  and exists(select from tw_identity.groups gr where gr.org_id=s.org_id and gr.id=s.group_id and gr.status<>'archived'),false);
 editable:=live and (mine or (tw_identity.stage_access_v1(s,a)=2 and tw_identity.routing_member_v1(s.org_id,s.group_id,a)));
 timely:=e.slot>now_local+(p->>'cutoff')::int*interval '1 hour';
 if editable then
  if status in ('needed','expired','cancelled','missed','repeat') then
   if not mine then actions:=array['book','propose'];
   elsif (p->>'self')::boolean then actions:=array['book'];end if;
  elsif status='proposed' then
   actions:=case when mine then array['accept','decline'] else array['cancel'] end;
  elsif status='scheduled' then
   if not mine or (timely and (p->>'cancel')::boolean) then actions:=array_append(actions,'cancel');end if;
   if not mine or (timely and (p->>'move')::boolean) then actions:=array_append(actions,'move');end if;
   if not mine and e.slot<=now_local then actions:=actions||array['attend','miss'];end if;
  elsif status='attended' and not mine then actions:=array['complete','repeat'];
  end if;
 end if;
 if with_slots and actions && array['move','book','propose'] then
  select coalesce(jsonb_agg(to_char(x.slot,'YYYY-MM-DD HH24:MI') order by x.slot),'[]') into slots
   from tw_identity.appointment_slots_v1(s,p) x where status<>'scheduled' or x.slot<>e.slot;
 end if;
 return jsonb_build_object('kind',p->>'kind','place',p->>'place','minutes',p->'minutes','cutoff',p->'cutoff',
  'self',p->'self','move',p->'move','cancel',p->'cancel','live',live,'mine',mine,'review',coalesce(flow,'received')='received',
  'state',case when not live and status in ('scheduled','proposed') then 'inactive' else status end,
  'seq',coalesce(e.seq,0),'time',to_char(e.slot,'YYYY-MM-DD HH24:MI'),'actions',actions,'slots',slots,
  'expires',case when status='proposed' then to_char(least((e.created_at at time zone 'Asia/Manila')+interval '24 hours',e.slot),'YYYY-MM-DD HH24:MI') end,
  'history',coalesce((select jsonb_agg(jsonb_build_object('seq',b.seq,'action',b.action,'staff',b.actor_id<>s.applicant_id,
   'time',to_char(b.slot,'YYYY-MM-DD HH24:MI'),'reason',b.reason,'at',b.created_at) order by b.seq desc) from
   (select * from tw_identity.appointment_events_v1 where submission_id=s.id order by seq desc limit 20) b),'[]'));
end $$;

-- case_activity_v1 already holds organization, group and receipt locks. Recheck
-- both revisions, authorization, the clock and availability inside those locks.
create function tw_identity.book_appointment_v1(s tw_identity.data_submissions,a uuid,rid uuid,b jsonb)
 returns void language plpgsql set search_path='' as $$
declare
 v jsonb;act text:=b->>'action';reason_text text:=nullif(btrim(b->>'reason'),'');pick text;
 next_state text;reserve boolean:=act in ('book','move','propose');prior tw_identity.appointment_events_v1%rowtype;
begin
 if rid is null or jsonb_typeof(b) is distinct from 'object' or b-array['action','seq','time','reason']<>'{}'
  or act is null or jsonb_typeof(b->'seq') is distinct from 'number' or length(reason_text)>1000
  or (b?'reason' and jsonb_typeof(b->'reason')<>'string')
  or reserve is distinct from (b?'time') then raise exception 'Check appointment' using errcode='22023';end if;
 select * into prior from tw_identity.appointment_events_v1 where actor_id=a and request_id=rid;
 if found then
  if prior.submission_id<>s.id or prior.action<>act or prior.seq<>(b->>'seq')::int+1 or prior.reason is distinct from reason_text
   or (reserve and to_char(prior.slot,'YYYY-MM-DD HH24:MI') is distinct from b->>'time')
   then raise exception 'Appointment conflict' using errcode='40001';end if;
  return;
 end if;
 v:=tw_identity.appointment_view_v1(s,a,reserve);
 if v is null or v->'seq' is distinct from b->'seq' then raise exception 'Refresh appointment' using errcode='40001';end if;
 if (v->'actions' ? act) is not true then raise exception 'Action unavailable' using errcode='42501';end if;
 if (act in ('move','cancel','decline','repeat','miss') or (act='complete' and v->>'kind'='inspection'))
  and coalesce(reason_text,'') !~ '[^[:space:]]' then raise exception 'Add a reason or findings' using errcode='22023';end if;
 pick:=case when reserve then b->>'time' else v->>'time' end;
 if reserve and (v->'slots' ? pick) is not true then raise exception 'Time unavailable' using errcode='40001';end if;
 next_state:=case act when 'propose' then 'proposed' when 'cancel' then 'cancelled' when 'decline' then 'cancelled'
  when 'attend' then 'attended' when 'miss' then 'missed' when 'complete' then 'completed' when 'repeat' then 'repeat' else 'scheduled' end;
 insert into tw_identity.appointment_events_v1(org_id,group_id,submission_id,seq,actor_id,request_id,action,slot,minutes,state,reason)
 values(s.org_id,s.group_id,s.id,(v->>'seq')::int+1,a,rid,act,pick::timestamp,(v->>'minutes')::int,next_state,reason_text);
end $$;

create function tw_identity.appointment_pending_v1(s tw_identity.data_submissions)
 returns boolean language sql stable set search_path='' as $$
 select tw_identity.appointment_rule_v1(s) is not null and not exists(select from tw_identity.appointment_events_v1
   where submission_id=s.id and state='completed')
$$;
create function tw_identity.guard_appointment_v1() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select from tw_identity.data_submissions s where s.id=new.submission_id and tw_identity.appointment_pending_v1(s))
  then raise exception 'Complete the required appointment first' using errcode='23514';end if;
 return new;
end $$;
create trigger appointment_approval_boundary before insert or update on tw_identity.data_case_workflow
 for each row when (new.state='approved' or new.decision='approved') execute function tw_identity.guard_appointment_v1();

create function tw_identity.agenda_v1(o uuid,g uuid,a uuid,info jsonb,p jsonb)
 returns jsonb language plpgsql stable set search_path='' as $$
declare d date:=(p->>'day')::date;items jsonb;
begin
 if not tw_identity.routing_member_v1(o,g,a) then raise exception 'Access denied' using errcode='42501';end if;
 if (p->>'groupRevision')::int is distinct from (info->>'revision')::int then raise exception 'Refresh group' using errcode='40001';end if;
 if d is null or p->>'day'<>to_char(d,'YYYY-MM-DD') or d not between date '2000-01-01' and date '9999-12-31'
 then raise exception 'Check date' using errcode='22023';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'receipt',s.receipt_id,'time',to_char(e.slot,'HH24:MI'),
  'minutes',e.minutes,'kind',tw_identity.appointment_rule_v1(s)->>'kind','state',tw_identity.appointment_state_v1(e),
  'place',tw_identity.appointment_rule_v1(s)->>'place') order by e.slot,e.seq),'[]') into items
 from tw_identity.appointment_events_v1 e join tw_identity.data_submissions s on s.id=e.submission_id
 join tw_identity.data_case_workflow w on w.submission_id=s.id
 where e.org_id=o and e.group_id=g and e.slot>=d and e.slot<d+1 and s.applicant_id<>a and tw_identity.stage_access_v1(s,a)>0
  and not exists(select from tw_identity.appointment_events_v1 later where later.submission_id=e.submission_id and later.seq>e.seq)
  and tw_identity.appointment_state_v1(e) not in ('expired','cancelled')
  and (e.state not in ('scheduled','proposed') or (w.state='in_review' and not tw_identity.awaiting_update_v1(s)
   and not exists(select from tw_identity.data_submissions r where r.replaces_id=s.id and r.status='submitted')));
 return jsonb_build_object('organizationId',o,'groupId',g,'action','agenda','revision',(info->>'revision')::int,'day',d,'entries',items);
end $$;

revoke all on function tw_identity.save_appointment_rule_v1(uuid,uuid,int,text,jsonb),
 tw_identity.appointment_rule_v1(tw_identity.data_submissions),tw_identity.appointment_state_v1(tw_identity.appointment_events_v1),
 tw_identity.appointment_slots_v1(tw_identity.data_submissions,jsonb),tw_identity.appointment_view_v1(tw_identity.data_submissions,uuid,boolean),
 tw_identity.book_appointment_v1(tw_identity.data_submissions,uuid,uuid,jsonb),tw_identity.appointment_pending_v1(tw_identity.data_submissions),
 tw_identity.guard_appointment_v1(),tw_identity.agenda_v1(uuid,uuid,uuid,jsonb,jsonb) from public,anon,authenticated,service_role;

create function pg_temp.add_appointment(n text,needle text,replacement text) returns void language plpgsql as $$
declare original text;
begin
 select pg_get_functiondef(oid) into strict original from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(original,needle))<>2 then raise exception 'Check appointment integration in %: %',n,needle;end if;
 execute replace(original,needle,replacement);
end $$;
select pg_temp.add_appointment('database_quota_scope_v1',$old$'group_routing_v1','staff_cover_v1'$old$,$new$'appointment_rules_v1','appointment_events_v1','group_routing_v1','staff_cover_v1'$new$);
select pg_temp.add_appointment('account_database_quota_v1',$old$'group_routing_v1','staff_cover_v1'$old$,$new$'appointment_rules_v1','appointment_events_v1','group_routing_v1','staff_cover_v1'$new$);
select pg_temp.add_appointment('group_dashboard_v1',$old$'balance','analytics')$old$,$new$'balance','analytics','agenda','appointment_rule')$new$);
select pg_temp.add_appointment('group_dashboard_v1',$old$if cmd in ('queue','analytics')$old$,$new$if cmd in ('queue','analytics','agenda')$new$);
select pg_temp.add_appointment('group_dashboard_v1',$old$if cmd='analytics' then return$old$,$new$if cmd='agenda' then return tw_identity.agenda_v1(o,g,a,info,p_input);end if;
  if cmd='analytics' then return$new$);
select pg_temp.add_appointment('group_dashboard_v1',$old$ elsif cmd='deadlines' then$old$,$new$ elsif cmd='appointment_rule' then
  if role_name is distinct from 'Owner' then raise exception 'Owner required' using errcode='42501';end if;
  perform tw_identity.save_appointment_rule_v1(o,g,(p_input->>'version')::int,p_input->>'stage',p_input->'rule');
  update tw_identity.groups set revision=revision+1 where org_id=o and id=g returning revision into rev;
  insert into tw_identity.audit(actor_id,org_id,target_id,event,group_revision) values(a,o,g,'group_appointment_rule_updated',rev);
 elsif cmd='deadlines' then$new$);
select pg_temp.add_appointment('queue_page_v1',$old$'key',t.stage_key,'label',t.label,'rule',$old$,$new$'key',t.stage_key,'label',t.label,'schedule',
    (select b.rule from tw_identity.appointment_rules_v1 b where b.org_id=o and b.group_id=g and b.stage_key=t.stage_key
     order by effective_at desc limit 1),'rule',$new$);
select pg_temp.add_appointment('case_activity_v1',$old$not in ('read','send','continue')$old$,$new$not in ('read','send','continue','appointment')$new$);
select pg_temp.add_appointment('case_activity_v1',$old$'expectedRevision','body','before'$old$,$new$'expectedRevision','body','before','booking','slots'$new$);
select pg_temp.add_appointment('case_activity_v1',$old$ if cmd='send' then$old$,$new$ if cmd='appointment' then
  if not allowed or p_input->'confirm' is distinct from 'true'::jsonb or
   p_input-array['action','organizationId','groupId','submissionId','requestId','expectedRevision','booking','confirm','timeline']<>'{}'
   then raise exception 'Check booking access' using errcode='42501';end if;
  if (p_input->>'expectedRevision')::int is distinct from r.revision then raise exception 'Refresh receipt' using errcode='40001';end if;
  perform tw_identity.book_appointment_v1(r,a,rid,p_input->'booking');
 end if;
 if cmd='send' then$new$);
select pg_temp.add_appointment('case_activity_v1',$old$'canSend',allowed,'activeId'$old$,$new$'appointment',tw_identity.appointment_view_v1(r,a,p_input->'slots'='true' and allowed),'canSend',allowed,'activeId'$new$);
select pg_temp.add_appointment('data_staff_detail',$old$'allowedCommands',to_jsonb(allowed)$old$,$new$'allowedCommands',case when 'approve'=any(allowed) and tw_identity.appointment_pending_v1(r) then to_jsonb(allowed)-'approve' else to_jsonb(allowed) end$new$);
select pg_temp.add_appointment('notice_feed_v1',$old$   select greatest(c.submitted_at,notice.when_at)$old$,$new$   select event_time,case when c.mine then 'applications' else 'assignments' end,event_kind,version_ref,
    case when c.mine and event_kind in ('appointment_needed','appointment_proposed','appointment_reminder') then 'visit' end,
    appointment_at
   from lateral (
    select e.created_at event_time,case when e.state='proposed' then 'appointment_proposed'
     when e.state='scheduled' then 'appointment_booked' when e.state='cancelled' then 'appointment_cancelled'
     when e.state='completed' then 'appointment_done' else 'appointment_changed' end event_kind,e.seq::text version_ref,
     case when e.state in ('scheduled','proposed') then e.slot at time zone 'Asia/Manila' end appointment_at
    from tw_identity.appointment_events_v1 e where e.submission_id=c.id and e.actor_id<>a
     and tw_identity.appointment_state_v1(e)<>'expired'
     and not exists(select from tw_identity.appointment_events_v1 newer where newer.submission_id=c.id and newer.seq>e.seq)
    union all
    select greatest(e.created_at,(e.slot at time zone 'Asia/Manila')-interval '24 hours'),'appointment_reminder',e.seq::text,
     e.slot at time zone 'Asia/Manila'
    from tw_identity.appointment_events_v1 e where e.submission_id=c.id and e.state='scheduled'
     and e.slot at time zone 'Asia/Manila'>statement_timestamp() and e.slot at time zone 'Asia/Manila'<=statement_timestamp()+interval '24 hours'
     and (e.actor_id=a or e.slot at time zone 'Asia/Manila'>=e.created_at+interval '24 hours')
     and not exists(select from tw_identity.appointment_events_v1 newer where newer.submission_id=c.id and newer.seq>e.seq)
    union all
    select min(t.created_at),'appointment_needed','review',null from tw_identity.data_case_events t
     where t.submission_id=c.id and t.state='in_review' and tw_identity.appointment_rule_v1(c.rec) is not null
     and not exists(select from tw_identity.appointment_events_v1 e where e.submission_id=c.id)
     having count(*)>0
   ) scheduling where (c.mine or c.responsible) and not c.replaced and not c.updating
     and (c.state='in_review' or event_kind='appointment_done')
   union all
   select greatest(c.submitted_at,notice.when_at)$new$);
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.appointment_rules_v1 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.appointment_rules_v1 for each statement execute function tw_identity.deny_unmetered_database_truncate_v1();
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.appointment_events_v1 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.appointment_events_v1 for each statement execute function tw_identity.deny_unmetered_database_truncate_v1();
notify pgrst,'reload schema';
