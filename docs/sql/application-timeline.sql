-- Timeline is an independent projection. Never widen the conversation or decision scope.
set local lock_timeout='4s';
create function tw_identity.application_timeline_v1(root tw_identity.data_submissions,viewer uuid,personal boolean)
 returns jsonb language sql stable set search_path='' as $$
 with recursive family(id) as (
  select root.id where viewer=tw_identity.actor() and (not personal or viewer=root.applicant_id)
  union
  select n.id from family b
  join tw_identity.data_submissions current_row on current_row.id=b.id
  cross join lateral (
   select source_id other from tw_identity.stage_visits_v1 where child_id=b.id
   union all select child_id from tw_identity.stage_visits_v1 where source_id=b.id
   union all select source_id from tw_identity.connected_visits_v1 where personal and child_id=b.id
   union all select child_id from tw_identity.connected_visits_v1 where personal and source_id=b.id
   union all select current_row.retry_of
   union all select current_row.replaces_id
   union all select x.id from tw_identity.data_submissions x where x.retry_of=b.id and x.status in ('draft','submitted')
   union all select x.id from tw_identity.data_submissions x where x.replaces_id=b.id and x.status in ('draft','submitted')
  ) k join tw_identity.data_submissions n on n.id=k.other and n.org_id=root.org_id
    and n.applicant_id=root.applicant_id and (personal or n.group_id=root.group_id)
    and (n.status='submitted' or (personal and n.status='draft'))
 ), scoped as materialized (
  select s.id,s.created_at,
   case when personal then 1 else coalesce(tw_identity.stage_access_v1(s,viewer),0) end permission,
   case when s.replaces_id is not null then 'revision'
    when s.retry_of is null then 'stage'
    when s.interactive_state ? 'entry' then 'retry' else 'restart' end kind
  from family b join tw_identity.data_submissions s on s.id=b.id
 ), sequenced as (
  select *,1+count(*) filter(where kind='restart') over w as run,
   count(*) filter(where kind in ('stage','restart')) over w as step
  from scoped window w as (order by created_at,id)
 ), numbered as (
  select *,dense_rank() over(partition by run order by step) as stage,
   row_number() over(partition by step order by created_at,id) as attempt,
   row_number() over(order by created_at,id) as pos,
   count(*) over() as total
  from sequenced
 ), windowed as materialized (
  select n.* from numbered n cross join (select pos from numbered where id=root.id) center_row
  where abs(n.pos-center_row.pos)<=10
 ), items as (
  select b.pos,b.total,case when b.permission=0 then jsonb_build_object('access','none') else
   jsonb_strip_nulls(jsonb_build_object(
    'access',case when b.permission=1 then 'read' else 'process' end,
    'id',s.id,'receipt',s.receipt_id,'group',g.name,'version',s.rule_version,
    'application',b.run,'stage',b.stage,'attempt',b.attempt,'kind',b.kind,
    'title',coalesce(f->>'title',g.name),'time',coalesce(s.submitted_at,s.created_at),
    'state',case when s.status='draft' then 'draft'
     when w.decision is not null then w.decision
     when exists(select from tw_identity.data_submissions x where x.replaces_id=s.id and x.status='submitted') then 'replaced'
     when tw_identity.awaiting_update_v1(s) then 'update_required'
     when s.interactive_state ? 'request' then 'needs_corrections'
     when w.state='in_review' and jsonb_array_length(coalesce(s.interactive_state->'history','[]'))>0 then 'resubmitted'
     else coalesce(w.state,'received') end,
    'events',coalesce((
     select jsonb_agg(jsonb_build_object('state',e.kind,'time',e.at_time) order by e.at_time,e.seq)
      from (
       select * from (
        select c.state kind,c.created_at at_time,c.revision::bigint seq from tw_identity.data_case_events c where c.submission_id=b.id
        union all
        select m.audience,m.sent_at,m.id from tw_identity.case_messages_v1 m where m.submission_id=b.id
         and m.org_id=root.org_id and m.audience in ('correction','corrected')
       ) events where at_time is not null order by at_time desc,seq desc limit 12
      ) e
    ),'[]')
   )) end as item
  from windowed b join tw_identity.data_submissions s on s.id=b.id
  join tw_identity.groups g on g.org_id=s.org_id and g.id=s.group_id
  left join tw_identity.data_case_workflow w on w.submission_id=s.id
  left join tw_identity.intake_rule_versions v on v.org_id=s.org_id and v.group_id=s.group_id and v.version=s.rule_version
  left join lateral jsonb_array_elements(v.interactive_definition->'forms') f on f->>'id'=s.interactive_state->'path'->>-1
 )
 select jsonb_build_object('items',jsonb_agg(item order by pos),'earlier',min(pos)>1,'later',max(pos)<max(total)) from items
$$;
revoke all on function tw_identity.application_timeline_v1(tw_identity.data_submissions,uuid,boolean)
 from public,anon,authenticated,service_role;

create function pg_temp.tw_patch(n text,old_text text,new_text text) returns void language plpgsql as $$
declare src text;
begin
 select pg_get_functiondef(oid) into strict src from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(src,old_text))<>2 then raise exception 'Review predecessor %',n;end if;
 execute replace(src,old_text,new_text);
end $$;

select pg_temp.tw_patch('case_activity_v1',$old$'targetVersion','retry','retryVersion']$old$,$new$'targetVersion','retry','retryVersion','timeline']$new$);

select pg_temp.tw_patch('case_activity_v1',$old$'messages',history,'visits',timeline,$old$,$new$'messages',history,'visits',timeline,
  'timeline',case when p_input->>'timeline' in ('applicant','staff') then
   tw_identity.application_timeline_v1(r,a,mine and p_input->>'timeline'='applicant') end,$new$);
drop function pg_temp.tw_patch(text,text,text);
