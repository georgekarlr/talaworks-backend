-- Apply in a single transaction. Retain existing RPC identities, caller checks and grants.
set local lock_timeout='650ms';
set local statement_timeout='12s';
do $guard$
begin
 if md5(pg_get_functiondef('tw_identity.notice_feed_v1(uuid)'::regprocedure)) <> '076925ff770fe9120cf1e5361d4b40e0'
    or md5(pg_get_functiondef('public.tw_action_center_v1(jsonb)'::regprocedure)) <> 'eb3f7fe3732f4eb89fe255e582240cff'
 then raise exception 'Review changed feed and RPC before applying'; end if;
end $guard$;

CREATE FUNCTION tw_identity.scoped_notice_feed_v1(a uuid, p_scope text, p_org uuid)
 RETURNS TABLE(key_id text, occurred timestamp with time zone, audience text, category text, kind text, todo text, org uuid, grp uuid, sid uuid, group_name text, stage text, receipt_ref text, deadline timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 with staff_groups as materialized (
  select k.org_id,k.group_id,k.preset from tw_identity.group_grants k
  join tw_identity.groups g on g.org_id=k.org_id and g.id=k.group_id and g.status<>'archived'
  where (p_scope is null or (p_scope='staff' and k.org_id=p_org))
   and k.principal_id=a and (k.preset='Owner')=(g.owner_id=a)
   and k.preset in ('Owner','Manager','Approver','Processor','Viewer') and tw_identity.member_of(k.org_id,a)
 ), visible as materialized (
  -- Applicant rows take priority when the viewer also holds a staff grant.
  -- Keep the streams disjoint. Staff permissions still come from live grants.
  select s as rec,true as mine,null::text as preset,1 as lvl
  from tw_identity.data_submissions s
  where (p_scope is null or p_scope='applicant') and s.applicant_id=a and s.status='submitted'
  union all
  select s,false,sg.preset,tw_identity.stage_access_v1(s,a)
  from staff_groups sg join tw_identity.data_submissions s
    on s.org_id=sg.org_id and s.group_id=sg.group_id
  where s.status='submitted' and s.applicant_id<>a
 ), cases as materialized (
  select b.rec,b.mine,b.preset,b.lvl,tw_identity.processing_clock_v1(b.rec) as clock_data,s.id,s.org_id,s.group_id,s.submitted_at,s.applicant_id,s.interactive_state as progress,
   coalesce(w.state,'received') as state,w.decision,w.closed_at,coalesce(coverage.backup,j.handler) as handler,
   case when coverage.backup is null then j.assigned_at else greatest(j.assigned_at,coverage.created_at,coverage.starts::timestamp at time zone 'Asia/Manila') end as assigned_at,
   coverage.created_at as covering,j.sequence_no,
   coalesce(ack.acknowledged_at is null and ack.submission_id is not null,false) as unconfirmed,ack.acknowledged_at,
   tw_identity.awaiting_update_v1(b.rec) as updating,
   exists(select from tw_identity.data_submissions updated where updated.replaces_id=s.id and updated.status='submitted') as replaced,
   not b.mine and b.lvl=2 and (j.handler is null or coalesce(coverage.backup,j.handler)=a) as responsible,
   g.name,coalesce(f->>'title','Application') as title
  from visible b join tw_identity.data_submissions s on s.id=(b.rec).id
  join tw_identity.groups g on g.org_id=s.org_id and g.id=s.group_id
  left join tw_identity.data_case_workflow w on w.submission_id=s.id
  left join tw_identity.group_assignments_v1 j on j.submission_id=s.id and j.org_id=s.org_id and j.group_id=s.group_id
  left join lateral tw_identity.active_cover_v1(s,j.handler) coverage on coalesce(w.state,'received') in ('received','in_review')
  left join tw_identity.output_receipts ack on ack.submission_id=s.id
  left join tw_identity.intake_rule_versions v on v.org_id=s.org_id and v.group_id=s.group_id and v.version=s.rule_version
  left join lateral jsonb_array_elements(v.interactive_definition->'forms') f on f->>'id'=s.interactive_state->'path'->>-1
  where b.lvl>0
 ), raw as (
  select c.id,event.* from cases c cross join lateral (
   select c.submitted_at at_time,'applications' cat,
    case when c.mine then 'received' when (c.rec).retry_of is not null or (c.rec).replaces_id is not null then 'resubmitted'
     else 'new' end code,'initial' ref,null::text task,null::timestamptz expires
   union all
   select event_time,case when c.mine then 'applications' else 'assignments' end,event_kind,version_ref,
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
   select greatest(c.submitted_at,notice.when_at),case when c.mine then 'applications' else 'assignments' end,
    notice.kind,c.clock_data->>'date',null,null
   from lateral (
    select case when c.clock_data->>'state'='overdue' then 'overdue'
                else 'due_soon' end as kind,
      (case when c.clock_data->>'state'='overdue' then (c.clock_data->>'date')::date+1
          else (c.clock_data->>'reminder')::date end)::timestamp at time zone 'Asia/Manila' as when_at
     where (c.responsible or (c.mine and c.clock_data->>'state'='overdue'))
    union all
    select 'escalated',(c.clock_data->>'escalation')::timestamp at time zone 'Asia/Manila'
     where not c.mine and c.lvl=2 and c.preset in ('Owner','Manager')
   ) notice
   where c.clock_data->>'state' in ('open','today','overdue') and notice.when_at<=statement_timestamp()
     and not (notice.kind='overdue' and not c.mine and c.preset in ('Owner','Manager') and
       coalesce((c.clock_data->>'escalation')::timestamp at time zone 'Asia/Manila'<=statement_timestamp(),false))
   union all
   select e.created_at,'decisions',e.state,e.revision::text,null,null from tw_identity.data_case_events e
    where e.submission_id=c.id and c.mine and e.state in ('in_review','approved','rejected')
   union all
   select c.submitted_at,'assignments','unassigned','pending','assign',null
    where c.responsible and c.preset in ('Owner','Manager') and c.handler is null
     and c.state in ('received','in_review') and not c.replaced and not c.updating
     and not coalesce(c.progress ? 'request',false)
     and exists(select from tw_identity.group_routing_v1 p where p.org_id=c.org_id and p.group_id=c.group_id and p.enabled)
   union all
   select c.assigned_at,'assignments',case when c.covering is null then 'assigned' else 'delegated' end,
    c.sequence_no::text||coalesce(extract(epoch from c.covering)::text,''),null,null
    where not c.mine and c.handler=a and not c.replaced and c.state in ('received','in_review')
   union all
   select m.sent_at,case when m.audience in ('corrected','correction') then 'applications' else 'messages' end,
    case when m.audience in ('corrected','correction') then m.audience else 'message' end,m.id::text,
    case when m.audience='correction' and c.progress ? 'request' and not c.updating and not c.replaced and c.state='in_review'
      and not exists(select from tw_identity.case_messages_v1 newer where newer.submission_id=c.id
        and newer.audience in ('correction','corrected') and newer.id>m.id) then 'correct' end,null
    from tw_identity.case_messages_v1 m where m.submission_id=c.id and m.org_id=c.org_id and m.author_id<>a
     and ((c.mine and m.audience in ('staff','correction')) or (not c.mine and m.audience in ('applicant','corrected')))
   union all
   select greatest(v.published_at,case when (c.rec).update_requested_version is not null then (c.rec).updated_at end),
     'applications','update',v.version::text,'update',null
    from tw_identity.intake_rule_versions v where c.mine and c.updating and not c.replaced and c.state in ('received','in_review')
    and v.org_id=c.org_id and v.group_id=c.group_id and v.version=coalesce(tw_identity.update_target_v1(c.rec),(c.rec).update_requested_version)
   union all
   select r.released_at,'files','released',r.draft_id::text,case when c.unconfirmed then 'acknowledge' end,null
    from tw_identity.approval_output_releases r where c.mine and r.submission_id=c.id
   union all
   select greatest(c.submitted_at,c.acknowledged_at,(select max(e.created_at) from tw_identity.data_case_events e
     where e.submission_id=c.id and e.state in ('approved','closed'))),
    'applications','next','next',case when tw_identity.outcome_for_v1(c.rec)->>'next'='optional' then null else 'continue' end,null
   where c.mine and not c.unconfirmed and not c.replaced
    and (c.decision='approved' or (c.state='closed' and c.decision is null and tw_identity.outcome_for_v1(c.rec)->>'role'='information'))
    and tw_identity.notice_next_v1(c.rec)
   union all
   select t.committed_at,'files','upload',t.id::text,null,null
    from tw_identity.attachment_reservations x join tw_identity.committed_attachments t on t.reservation_id=x.id
    where x.submission_id=c.id and x.org_id=c.org_id and x.group_id=c.group_id and x.applicant_id<>a
     and (c.mine or x.applicant_id=c.applicant_id) and t.committed_at>c.submitted_at
     and x.released_at is null and x.cleanup_requested_at is null
   union all
   select (part->>'sentAt')::timestamptz,'messages','answer',idx::text,null,null
    from jsonb_array_elements(c.progress->'contributions') with ordinality contributions(part,idx)
    where part ? 'answer' and part->>'author'<>a::text and (c.mine or part->>'author'=c.applicant_id::text)
   union all
   select greatest(d.due-interval '7 days',d.start_at),'files','expiry',extract(epoch from d.due)::text,null,d.due
    from (
     select x.start_at,x.start_at+p.days*interval '24 hours' as due from tw_identity.rejected_retention_v1 p
     join tw_identity.attachment_reservations r on r.org_id=p.org_id and r.group_id=p.group_id
     join tw_identity.storage_attempts_v2 st on st.applicant_reservation_id=r.id and st.mode='talaworks_managed'
       and st.published_at is not null and st.cleaned_at is null and st.recovery_frozen_at is null
     cross join lateral (select greatest(p.enabled_at,coalesce(c.closed_at,(c.rec).updated_at,'infinity'),
       tw_identity.file_last_unused_v1(r.id)) as start_at) x
     where c.mine and c.decision='rejected' and r.submission_id=c.id and r.applicant_id=a and r.org_id=c.org_id and r.group_id=c.group_id
      and r.released_at is null and r.cleanup_requested_at is null order by due limit 1
    ) d where d.due<=statement_timestamp()+interval '7 days'
  ) event
 ), ranked as (
  select raw.*,row_number() over(partition by id order by (code in ('new','resubmitted','assigned','delegated','corrected','upload','answer')) desc,
    at_time desc,ref desc,code) as priority from raw where at_time is not null
 ), notices as (
  select c.*,r.at_time,r.cat,r.code,r.ref,r.expires,case
   when r.priority=1 and c.responsible and not c.replaced and not c.updating and c.state in ('received','in_review')
    and not coalesce(c.progress ? 'request',false)
    and (c.state='in_review' or tw_identity.decision_permitted_v1(c.rec,a,'start_review'))
    then case when c.state='received' then 'start' else 'review' end
   else r.task end as action
  from ranked r join cases c on c.id=r.id
 )
 select encode(sha256(convert_to(n.id::text||':'||n.code||':'||n.ref,'UTF8')),'hex'),n.at_time,
   case when n.mine then 'applicant' else 'staff' end,n.cat,n.code,n.action,n.org_id,n.group_id,n.id,n.name,n.title,left((n.rec).receipt_id::text,8),n.expires
 from notices n where n.action is not null or n.at_time>=statement_timestamp()-interval '30 days' or n.code='expiry'
$function$;
revoke all on function tw_identity.scoped_notice_feed_v1(uuid,text,uuid) from public,anon,authenticated,service_role;

do $test$
declare checked record;
begin
 select * into checked from (with accounts as materialized (
 select distinct g.owner_id as actor,g.org_id as org from tw_identity.groups g where g.name='D3 Workflow Test'
 union
 select distinct s.applicant_id,s.org_id from tw_identity.data_submissions s join tw_identity.groups g on g.id=s.group_id and g.org_id=s.org_id where g.name='D3 Workflow Test'
), baseline as materialized (
 select u.actor,u.org as workspace,n.* from accounts u cross join lateral tw_identity.notice_feed_v1(u.actor) n
), scopes(scope_name) as (values ('staff'),('applicant'),('both'),('outside')),
expected as (
 select s.scope_name,b.* from baseline b cross join scopes s where s.scope_name='both' or
  (s.scope_name=b.audience and (b.audience='applicant' or b.org=b.workspace))
), actual as (
 select s.scope_name,u.actor,u.org as workspace,n.* from accounts u cross join scopes s
 cross join lateral tw_identity.scoped_notice_feed_v1(u.actor,
  case when s.scope_name='outside' then 'staff' when s.scope_name<>'both' then s.scope_name end,
  case s.scope_name when 'staff' then u.org when 'outside' then '00000000-0000-0000-0000-000000000000'::uuid end) n
), diff as (
 (select * from expected except all select * from actual)
 union all (select * from actual except all select * from expected)
)
select (select count(*) from accounts) as accounts,(select count(*) from expected) as checked,(select count(*) from diff) as differences) as comparison;
 if checked.differences<>0 then raise exception 'Unexpected workspace notice differences'; end if;
end $test$;

CREATE OR REPLACE FUNCTION tw_identity.notice_feed_v1(a uuid)
 RETURNS TABLE(key_id text, occurred timestamp with time zone, audience text, category text, kind text, todo text, org uuid, grp uuid, sid uuid, group_name text, stage text, receipt_ref text, deadline timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select * from tw_identity.scoped_notice_feed_v1(a,null,null)
$function$;

CREATE OR REPLACE FUNCTION public.tw_action_center_v1(p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 a uuid:=tw_identity.actor();cmd text:=p_input->>'action';tab text:=coalesce(p_input->>'filter','all');
 audience_key text:=coalesce(p_input->>'audience','both');pg int:=coalesce((p_input->>'page')::int,0);
 -- Structured audiences identify a workspace. Older clients send role strings.
 workspace boolean:=jsonb_typeof(p_input->'audience')='object';
 org_id uuid; workspace_key text; muted_override jsonb;
 ignored text[];batch text[];result jsonb;signature text;selected text:=p_input->>'id';
begin
 perform tw_identity.require_data_processing();
 if workspace then
  audience_key:=p_input#>>'{audience,role}';
  if audience_key='applicant' and p_input->'audience'='{"role":"applicant"}'::jsonb then
   workspace_key:='applicant';
  elsif audience_key='staff' and (p_input->'audience')-'organizationId' in ('{"role":"staff"}'::jsonb,'{"role":"staff","assignmentAlerts":true}'::jsonb)
    and jsonb_typeof(p_input#>'{audience,organizationId}')='string' then
   org_id:=(p_input#>>'{audience,organizationId}')::uuid;
   if tw_identity.member_of(org_id,a) is not true then
    raise exception 'Organization access required' using errcode='42501';
   end if;
   workspace_key:='staff:'||org_id::text;
  else raise exception 'Invalid workspace' using errcode='22023';end if;
 end if;
 if a is null or p_input is null or jsonb_typeof(p_input)<>'object' or octet_length(p_input::text)>1024
  or p_input-array['action','filter','audience','page','id','stamp','muted','email','mailPrefs']<>'{}'::jsonb
  or cmd is null or cmd not in ('list','count','read','read_all','settings')
  or tab not in ('all','unread','action') or audience_key not in ('both','applicant','staff')
  or pg not between 0 and 100000 then raise exception 'Invalid request' using errcode='22023';end if;
 if cmd not in ('list','count') then
  insert into tw_identity.notice_settings_v1(viewer) values(a) on conflict do nothing;
  perform from tw_identity.notice_settings_v1 where viewer=a for update;
 end if;
 if p_input ? 'email' and cmd<>'settings' then raise exception 'Invalid preferences' using errcode='22023';end if;
 if cmd='settings' then
  if p_input ? 'email' then
   if jsonb_typeof(p_input->'email') is distinct from 'array' or jsonb_array_length(p_input->'email')>8 or exists(
     select from jsonb_array_elements_text(p_input->'email') k where k is null or k not in (
      'applicant.applications','applicant.messages','applicant.decisions','applicant.files',
      'staff.applications','staff.messages','staff.files','staff.assignments'))
   then raise exception 'Invalid preferences' using errcode='22023';end if;
   if workspace and exists(select from jsonb_array_elements_text(p_input->'email') k where split_part(k,'.',1)<>audience_key)
    then raise exception 'Invalid email audience' using errcode='22023';end if;
   delete from tw_identity.notice_email_choices_v1 where viewer=a
    and (workspace_key is null or split_part(topic,'.',1)=audience_key) and not ((p_input->'email') ? topic);
   insert into tw_identity.notice_email_choices_v1(viewer,topic)
    select a,k from jsonb_array_elements_text(p_input->'email') k on conflict do nothing;
  end if;
  if jsonb_typeof(p_input->'muted') is distinct from 'array' or jsonb_array_length(p_input->'muted')>5 or exists(
   select from jsonb_array_elements_text(p_input->'muted') k where k is null or k not in ('messages','files','decisions','assignments','applications'))
   then raise exception 'Invalid preferences' using errcode='22023';end if;
  ignored:=array(select distinct jsonb_array_elements_text(p_input->'muted') order by 1);
  if workspace then
   update tw_identity.notice_settings_v1
    set workspace_muted=jsonb_set(workspace_muted,array[workspace_key],to_jsonb(ignored))
    where viewer=a;
  else
   update tw_identity.notice_settings_v1 set muted=ignored where viewer=a;
  end if;
 end if;
 select muted,workspace_muted->workspace_key into ignored,muted_override
  from tw_identity.notice_settings_v1 where viewer=a;
 if muted_override is not null then
  ignored:=array(select jsonb_array_elements_text(muted_override));
 else ignored:=coalesce(ignored,'{}');end if;
 with visible as materialized (
  select f.key_id,f.occurred,f.audience,f.category,f.kind,
   case when f.todo in ('start','review') and bool_or(f.kind='unassigned') over (partition by f.sid)
     then null else f.todo end as todo,
   f.org,f.grp,f.sid,f.group_name,f.stage,f.receipt_ref,f.deadline,seen.notice_id is null as unseen
  from tw_identity.scoped_notice_feed_v1(a,case when workspace then audience_key end,org_id) f left join tw_identity.notice_reads_v1 seen on seen.viewer=a and seen.notice_id=f.key_id
  where (f.kind<>'unassigned' or (audience_key='staff' and p_input#>'{audience,assignmentAlerts}'='true'::jsonb))
   and (workspace_key is null or (f.audience=audience_key and (org_id is null or f.org=org_id)))
   and (f.todo is not null or not (f.category=any(ignored)))
 ), scoped as (
  select * from visible where audience_key='both' or audience=audience_key
 ), filtered as (
  select * from scoped where tab='all' or (tab='action' and todo is not null) or (tab='unread' and unseen)
 ), summary as (
  select count(*) as matches,least(pg,greatest(0,(count(*)-1)/20)) as actual,
    case when cmd<>'count' then coalesce(array_agg(key_id order by key_id) filter(where unseen),'{}') end as keys
  from filtered
 ), items as (
  select * from filtered order by occurred desc,key_id limit case when cmd='count' then 0 else 20 end offset (select actual*20 from summary)
 )
 select jsonb_build_object('unread',(select count(*) from visible where unseen),
   'all',(select count(*) from scoped),'pending',(select count(*) from scoped where todo is not null),
   'newCount',(select count(*) from scoped where unseen),'matched',matches,'matchingUnread',coalesce(cardinality(keys),0),'page',actual,'muted',ignored,
   'items',coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
     'id',key_id,'time',occurred,'audience',audience,'kind',kind,'action',todo,'group',group_name,'stage',stage,'reference',receipt_ref,
     'organizationId',org,'groupId',grp,'submissionId',sid,'unread',unseen,'expires',deadline,'staff',tw_identity.notice_staff_v1(a,sid,kind,key_id,false),
    'applicant',case when audience='staff' then tw_identity.applicant_label_v1(sid) end))
      order by occurred desc,key_id) from items),'[]')),keys
 into result,batch from summary;
 signature:=encode(sha256(convert_to(coalesce(workspace_key||':'||tab||':','')||
  coalesce(array_to_string(batch,','),''),'UTF8')),'hex');
 if cmd='read_all' and (p_input->>'stamp') is distinct from signature then
  raise exception 'Notifications changed' using errcode='40001';end if;
 if cmd in ('read','read_all') then
  if cmd='read' then
   if selected is null or selected !~ '^[0-9a-f]{64}$' then raise exception 'Invalid notification' using errcode='22023';end if;
   if not (selected=any(batch)) and not exists(select from tw_identity.notice_reads_v1 where viewer=a and notice_id=selected)
    then raise exception 'Refresh notifications' using errcode='40001';end if;
   batch:=array[selected];
  end if;
  insert into tw_identity.notice_reads_v1(viewer,notice_id) select a,unnest(batch) on conflict do nothing;
  return public.tw_action_center_v1((p_input-'id'-'stamp')||'{"action":"list"}'::jsonb);
 end if;
 if p_input->'mailPrefs'='true'::jsonb then
  result:=result||jsonb_build_object('mailReady',exists(select from tw_identity.notice_email_start_v1 where verified_at>now()-interval '25 hours'),
    'email',array(select topic from tw_identity.notice_email_choices_v1 where viewer=a
     and (workspace_key is null or split_part(topic,'.',1)=audience_key) order by topic));
 end if;
 return result||jsonb_build_object('stamp',signature);
end $function$;
