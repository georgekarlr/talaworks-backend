-- In-app notifications are projected from confirmed records. The only new
-- persistent state belongs to the signed-in account. Never copy answers, names
-- of attachments, messages or decision reasons into the inbox.
set local lock_timeout='4s';
create table tw_identity.notice_settings_v1(
 viewer uuid primary key, muted text[] not null default '{}',
 check (cardinality(muted)<=5 and muted <@ array['messages','files','decisions','assignments','applications'])
);
create table tw_identity.notice_reads_v1(
 viewer uuid not null, notice_id text not null check(notice_id ~ '^[0-9a-f]{64}$'),
 seen_at timestamptz not null default clock_timestamp(),primary key(viewer,notice_id)
);
alter table tw_identity.notice_settings_v1 enable row level security;
alter table tw_identity.notice_reads_v1 enable row level security;
revoke all on tw_identity.notice_settings_v1,tw_identity.notice_reads_v1 from public,anon,authenticated,service_role;

-- A connected group and an in-group checkpoint have distinct continuation rules.
create function tw_identity.notice_next_v1(s tw_identity.data_submissions) returns boolean
 language plpgsql stable set search_path='' as $$
declare policy jsonb;dest tw_identity.group_connections_v1%rowtype;
begin
 if s.interactive_state->>'nextForm' is not null then
  return not exists(select from tw_identity.stage_visits_v1 v join tw_identity.data_submissions c on c.id=v.child_id
   where v.source_id=s.id and c.status='submitted') and tw_identity.live_version_v1(s.org_id,s.group_id,s.rule_version)
   and tw_identity.native_applicant_eligible(s.org_id,s.group_id);
 end if;
 policy:=tw_identity.outcome_for_v1(s);
 if coalesce(policy->>'next','') not in ('optional','required')
  or exists(select from tw_identity.connected_visits_v1 v left join tw_identity.data_submissions c on c.id=v.child_id
     where v.child_id=s.id or (v.source_id=s.id and (v.child_id is null or c.status='submitted'))) then return false;end if;
 select * into dest from tw_identity.group_connections_v1 where org_id=s.org_id and source_id=s.group_id and id=(policy->>'connection')::uuid;
 return found and tw_identity.connection_valid_v1(dest) and tw_identity.native_applicant_eligible(s.org_id,dest.target_id);
end $$;

create function tw_identity.notice_feed_v1(a uuid)
 returns table(key_id text,occurred timestamptz,audience text,category text,kind text,todo text,org uuid,grp uuid,
  sid uuid,group_name text,stage text,receipt_ref text,deadline timestamptz)
 language sql stable set search_path='' as $$
 with staff_groups as materialized (
  select k.org_id,k.group_id,k.preset from tw_identity.group_grants k
  join tw_identity.groups g on g.org_id=k.org_id and g.id=k.group_id and g.status<>'archived'
  where k.principal_id=a and (k.preset='Owner')=(g.owner_id=a)
   and k.preset in ('Owner','Manager','Approver','Processor','Viewer') and tw_identity.member_of(k.org_id,a)
 ), visible as materialized (
  select s as rec,s.applicant_id=a as mine,sg.preset,case when s.applicant_id=a then 1 else tw_identity.stage_access_v1(s,a) end as lvl
  from tw_identity.data_submissions s left join staff_groups sg on sg.org_id=s.org_id and sg.group_id=s.group_id
  where s.status='submitted' and (s.applicant_id=a or sg.group_id is not null)
 ), cases as materialized (
  select b.rec,b.mine,s.id,s.org_id,s.group_id,s.submitted_at,s.applicant_id,s.interactive_state as progress,
   coalesce(w.state,'received') as state,w.decision,w.closed_at,j.handler,j.assigned_at,j.sequence_no,
   coalesce(ack.acknowledged_at is null and ack.submission_id is not null,false) as unconfirmed,ack.acknowledged_at,
   tw_identity.awaiting_update_v1(b.rec) as updating,
   exists(select from tw_identity.data_submissions updated where updated.replaces_id=s.id and updated.status='submitted') as replaced,
   not b.mine and b.lvl=2 and (j.handler is null or j.handler=a) as responsible,
   g.name,coalesce(f->>'title','Application') as title
  from visible b join tw_identity.data_submissions s on s.id=(b.rec).id
  join tw_identity.groups g on g.org_id=s.org_id and g.id=s.group_id
  left join tw_identity.data_case_workflow w on w.submission_id=s.id
  left join tw_identity.group_assignments_v1 j on j.submission_id=s.id and j.org_id=s.org_id and j.group_id=s.group_id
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
   select e.created_at,'decisions',e.state,e.revision::text,null,null from tw_identity.data_case_events e
    where e.submission_id=c.id and c.mine and e.state in ('in_review','approved','rejected')
   union all
   select c.assigned_at,'assignments','assigned',c.sequence_no::text,null,null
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
  select raw.*,row_number() over(partition by id order by (code in ('new','resubmitted','assigned','corrected','upload','answer')) desc,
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
$$;
revoke all on function tw_identity.notice_next_v1(tw_identity.data_submissions),tw_identity.notice_feed_v1(uuid)
 from public,anon,authenticated,service_role;

-- Account-local mutations. A bulk read must match the exact set shown by the
-- preceding query so that a newly arrived event cannot be cleared accidentally.
create function public.tw_action_center_v1(p_input jsonb) returns jsonb language plpgsql
 security definer set search_path='' as $$
declare
 a uuid:=tw_identity.actor();cmd text:=p_input->>'action';tab text:=coalesce(p_input->>'filter','all');
 audience_key text:=coalesce(p_input->>'audience','both');pg int:=coalesce((p_input->>'page')::int,0);
 ignored text[];batch text[];result jsonb;signature text;selected text:=p_input->>'id';
begin
 perform tw_identity.require_data_processing();
 if a is null or p_input is null or jsonb_typeof(p_input)<>'object' or octet_length(p_input::text)>1024
  or p_input-array['action','filter','audience','page','id','stamp','muted']<>'{}'::jsonb
  or cmd is null or cmd not in ('list','count','read','read_all','settings')
  or tab not in ('all','unread','action') or audience_key not in ('both','applicant','staff')
  or pg not between 0 and 100000 then raise exception 'Invalid request' using errcode='22023';end if;
 if cmd not in ('list','count') then
  insert into tw_identity.notice_settings_v1(viewer) values(a) on conflict do nothing;
  perform from tw_identity.notice_settings_v1 where viewer=a for update;
 end if;
 if cmd='settings' then
  if jsonb_typeof(p_input->'muted') is distinct from 'array' or jsonb_array_length(p_input->'muted')>5 or exists(
   select from jsonb_array_elements_text(p_input->'muted') k where k is null or k not in ('messages','files','decisions','assignments','applications'))
   then raise exception 'Invalid preferences' using errcode='22023';end if;
  update tw_identity.notice_settings_v1 set muted=array(select distinct jsonb_array_elements_text(p_input->'muted') order by 1)
   where viewer=a;
 end if;
 select muted into ignored from tw_identity.notice_settings_v1 where viewer=a;
 ignored:=coalesce(ignored,'{}');
 with visible as materialized (
  select f.*,seen.notice_id is null as unseen
  from tw_identity.notice_feed_v1(a) f left join tw_identity.notice_reads_v1 seen on seen.viewer=a and seen.notice_id=f.key_id
  where f.todo is not null or not (f.category=any(ignored))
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
     'organizationId',org,'groupId',grp,'submissionId',sid,'unread',unseen,'expires',deadline))
      order by occurred desc,key_id) from items),'[]')),keys
 into result,batch from summary;
 signature:=encode(sha256(convert_to(coalesce(array_to_string(batch,','),''),'UTF8')),'hex');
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
 return result||jsonb_build_object('stamp',signature);
end $$;
revoke all on function public.tw_action_center_v1(jsonb) from public,anon,service_role;
grant execute on function public.tw_action_center_v1(jsonb) to authenticated;
notify pgrst,'reload schema';
