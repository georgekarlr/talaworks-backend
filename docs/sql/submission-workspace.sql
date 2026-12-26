-- After stage-permissions. All capabilities are reached through the existing dashboard RPC.
set local lock_timeout='4s';
create table tw_identity.queue_titles_v1(
 org_id uuid not null,group_id uuid not null,version int not null,item_id uuid not null,
 primary key(org_id,group_id,version),foreign key(org_id,group_id) references tw_identity.groups(org_id,id));
create table tw_identity.task_history_v1(
 org_id uuid not null,group_id uuid not null,submission_id uuid references tw_identity.data_submissions(id),
 sequence_no integer not null,changed_at timestamptz not null default clock_timestamp(),
 actor_id uuid not null,previous_id uuid,handler uuid not null,reason text check(length(reason) between 1 and 300),
 primary key(submission_id,sequence_no),foreign key(org_id,group_id) references tw_identity.groups(org_id,id));
create function pg_temp.queue_patch(n text,old_text text,new_text text) returns void language plpgsql as $$
declare src text;
begin
 select pg_get_functiondef(oid) into strict src from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(src,old_text))<>2 then raise exception 'Unexpected predecessor %',n;end if;
 execute replace(src,old_text,new_text);
end $$;
do $$
declare n text;
begin
 foreach n in array array['database_quota_scope_v1','account_database_quota_v1'] loop
  perform pg_temp.queue_patch(n,'''stage_limits_v1'',''group_takeover_v1''','''task_history_v1'',''queue_titles_v1'',''stage_limits_v1'',''group_takeover_v1''');
 end loop;
 foreach n in array array['task_history_v1','queue_titles_v1'] loop
  execute format('alter table tw_identity.%I enable row level security',n);
  execute format('revoke all on tw_identity.%I from public,anon,authenticated,service_role',n);
  execute format('create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.%I for each row execute function tw_identity.account_database_quota_v1()',n);
  execute format('create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.%I for each statement execute function tw_identity.deny_unmetered_database_truncate_v1()',n);
 end loop;
end $$;

create index task_corrections_v1 on tw_identity.audit(org_id,target_id,actor_id,created_at desc) where event='interactive_request';
create index task_message_time_v1 on tw_identity.case_messages_v1(submission_id,sent_at desc);
-- The same assignment stays in place until a subsequent claim commits.
-- A correction request is also activity from the handler.
select pg_temp.queue_patch('takeover_ready_v1','greatest(j.assigned_at,',
 $sql$greatest(j.assigned_at,
   (select max(created_at) from tw_identity.audit where org_id=j.org_id and target_id=sid and actor_id=j.handler and event='interactive_request'),$sql$);

create function tw_identity.queue_fields_v1(o uuid,g uuid,v int)
returns table(item uuid,label text) language sql stable set search_path='' as $$
 select (q->>'id')::uuid,left((f->>'title')||' · '||(q->>'label'),240)
 from tw_identity.intake_rule_versions r cross join lateral jsonb_array_elements(r.interactive_definition->'forms') f
 cross join lateral jsonb_array_elements(f->'items') q
 where r.org_id=o and r.group_id=g and r.version=v and q->>'kind'='short_text'
$$;

-- Only the permitted receipt's own path may supply answers. Earlier visits, draft data
-- and hidden forms never supply titles or searchable text.
create function tw_identity.queue_page_v1(o uuid,g uuid,a uuid,info jsonb,p jsonb)
returns jsonb language plpgsql stable set search_path='' as $$
declare
 delay_min int:=coalesce((select minutes from tw_identity.group_takeover_v1 where group_id=g and org_id=o),0);
 pg int:=coalesce((p->>'page')::int,0); ver int; owner_access boolean:=info->>'myRole'='Owner';
 manager boolean:=info->>'myRole' in ('Owner','Manager');
 term text:=lower(btrim(coalesce(p->>'search',''))); bucket text:=coalesce(p->>'bucket','all');
 lane_filter text:=coalesce(p->>'lane',''); stage_filter int:=coalesce((p->>'stage')::int,0);
 person uuid:=(p->>'handler')::uuid; one_id uuid:=(p->>'submissionId')::uuid;
 oldest boolean:=coalesce(p->>'order'='oldest',false); result jsonb;
 task tw_identity.data_submissions%rowtype; assignee uuid; active boolean; can_act boolean;
begin
 if pg not between 0 and 100000 or length(term)>100 or stage_filter not between 0 and 12
  or bucket not in ('all','mine','open','waiting','takeover','done','progress')
  or lane_filter not in ('','received','review','waiting','decision','done') or (person is not null and not manager)
  then raise exception 'Invalid queue filter' using errcode='22023';end if;
 if one_id is not null then
  select * into task from tw_identity.data_submissions where id=one_id and org_id=o and group_id=g and status='submitted';
  if not found or tw_identity.stage_access_v1(task,a)=0 then raise exception 'Task unavailable' using errcode='42501';end if;
 end if;
 select max(version) into ver from tw_identity.intake_rule_versions where org_id=o and group_id=g;
 with permitted as materialized (
  select s.id,tw_identity.stage_access_v1(s,a) as access_level
  from tw_identity.data_submissions s where s.org_id=o and s.group_id=g and s.status='submitted' and (one_id is null or s.id=one_id)
 ), visible as materialized (
  select s.id,s.receipt_id,s.rule_version,s.submitted_at,s.revision,s.applicant_id=a as own,
   z.access_level<2 or s.applicant_id=a as read_only,
   coalesce(w.state,'received') as state,w.decision,
   case when w.state='closed' then 'done'
    when s.interactive_state ? 'request' or (w.state='approved' and ack.submission_id is not null and ack.acknowledged_at is null) then 'waiting'
    when w.state in ('approved','rejected') then 'decision'
    when w.state='in_review' then 'review' else 'received' end as lane,
   coalesce(s.interactive_state ? 'request',false) as correction,
   coalesce(jsonb_array_length(s.interactive_state->'history'),0)>0 as corrected,
   coalesce(w.state,'received') in ('received','in_review') as pending,
   j.handler,coalesce(j.sequence_no,0) as seq,
   coalesce(j.handler<>a and z.access_level=2 and s.applicant_id<>a and coalesce(w.state,'received') in ('received','in_review')
    and delay_min>0 and tw_identity.takeover_ready_v1(s.id,delay_min),false) as ready,
   greatest(s.submitted_at,s.updated_at,j.assigned_at,ack.acknowledged_at,
    (select max(m.sent_at) from tw_identity.case_messages_v1 m where m.submission_id=s.id)) as updated,
   coalesce(f.form->>'title','Application') as route,
   coalesce(f.num,1) as step,coalesce(f.total,1) as steps,
   f.form->'outcome'->>'delivery' as delivery,
   case when t.item_id is not null and exists(
    select 1 from jsonb_array_elements(v.interactive_definition->'forms') fm,jsonb_array_elements(fm->'items') itm
    where s.interactive_state->'path' ? (fm->>'id') and itm->>'id'=t.item_id::text and itm->>'kind'='short_text')
    then nullif(left(btrim(s.interactive_state->'answers'->>t.item_id::text),100),'') end as caption
  from permitted z join tw_identity.data_submissions s on s.id=z.id
  join tw_identity.intake_rule_versions v on v.org_id=o and v.group_id=g and v.version=s.rule_version
  left join tw_identity.queue_titles_v1 t on t.org_id=o and t.group_id=g and t.version=s.rule_version
  left join tw_identity.data_case_workflow w on w.submission_id=s.id
  left join tw_identity.output_receipts ack on ack.submission_id=s.id
  left join tw_identity.group_assignments_v1 j on j.submission_id=s.id
  left join lateral (
    select m.form,array_position(st.ids,m.form->>'stage') as num,cardinality(st.ids) as total
    from jsonb_array_elements(v.interactive_definition->'forms') m(form)
    cross join lateral (select array_agg(stage order by pos) ids from (
     select u->>'stage' stage,min(idx) pos from jsonb_array_elements(v.interactive_definition->'forms') with ordinality x(u,idx) group by 1
    ) ord) st where m.form->>'id'=s.interactive_state->'path'->>-1 limit 1
  ) f on true
  where z.access_level>0
 ), matched as (
  select * from visible x where (person is null or (x.handler=person and x.pending))
   and (stage_filter=0 or step=stage_filter) and (lane_filter='' or lane=lane_filter)
   and (term='' or strpos(lower(concat_ws(' ',caption,route,receipt_id::text)),term)>0)
   and case bucket when 'mine' then handler=a and pending and not read_only when 'open' then handler is null and pending
    when 'waiting' then lane='waiting' when 'takeover' then ready when 'done' then lane='done' when 'progress' then lane='review' else true end
 ), page_rows as (
  select * from matched order by case when oldest then updated end asc,updated desc,id limit 20 offset pg*20
 )
 select jsonb_build_object('organizationId',o,'groupId',g,'revision',(info->>'revision')::int,'action','queue','page',pg,
  'minutes',delay_min,'role',info->>'myRole','version',ver,'matched',(select count(*) from matched),
  'counts',(select jsonb_build_object('all',count(*),'mine',count(*) filter(where handler=a and pending and not read_only),
    'open',count(*) filter(where handler is null and pending),'waiting',count(*) filter(where lane='waiting'),
    'progress',count(*) filter(where lane='review'),'takeover',count(*) filter(where ready),'done',count(*) filter(where lane='done'),
    'maxStage',coalesce(max(steps),1)) from visible),
  'loads',case when manager and one_id is null then coalesce((select jsonb_agg(jsonb_build_object('id',handler,'count',n))
    from (select handler,count(*) n from visible where pending and handler is not null group by handler) team),'[]') else '[]'::jsonb end,
  'cases',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'receipt',x.receipt_id,'version',x.rule_version,'time',x.submitted_at,
   'revision',x.revision,'title',coalesce(x.caption,x.route),'route',x.route,'stage',x.step,'stages',x.steps,
   'lane',x.lane,'state',x.state,'decision',x.decision,'handler',x.handler,'sequence',x.seq,'takeover',x.ready,
   'readOnly',x.read_only,'mine',x.own,'assignedToMe',coalesce(x.handler=a,false),'changed',x.updated,
   'next',case when x.read_only then 'View receipt' when x.lane='done' then 'View history'
    when x.correction then 'Awaiting correction' when x.lane='waiting' then 'Awaiting confirmation'
    when x.lane='decision' then 'Check closure' when x.lane='received' then 'Start review'
    when x.corrected then 'Review correction' when x.delivery='required_files' then 'Prepare document'
    when x.delivery='optional_files' then 'Review delivery' else 'Review application' end)
    order by case when oldest then updated end asc,updated desc,id) from page_rows x),'[]'))
 into result;
 if one_id is null and owner_access and ver is not null then
  result:=result||jsonb_build_object('titleField',(select item_id from tw_identity.queue_titles_v1 where org_id=o and group_id=g and version=ver),
    'fields',coalesce((select jsonb_agg(jsonb_build_object('id',item,'label',label)) from tw_identity.queue_fields_v1(o,g,ver)),'[]'));
 end if;
 if one_id is not null then
  select handler into assignee from tw_identity.group_assignments_v1 where submission_id=one_id;
  active:=coalesce((result->'cases'->0->>'state') in ('received','in_review'),false);
  can_act:=tw_identity.stage_access_v1(task,a)=2 and task.applicant_id<>a;
  result:=result||jsonb_build_object('self',a,'candidates',case when active and can_act then coalesce((
   select jsonb_agg(jsonb_build_object('id',k.principal_id,'role',k.preset,'name',
     case when k.principal_id=a then 'You' when manager then u.email else split_part(u.email,'@',1)||' · '||left(k.principal_id::text,6) end)
     order by k.principal_id=a desc,k.preset,k.principal_id)
   from tw_identity.group_grants k join auth.users u on u.id=k.principal_id
   where k.org_id=o and k.group_id=g and k.principal_id<>task.applicant_id and k.principal_id is distinct from assignee
    and k.preset in ('Owner','Manager','Processor','Approver') and tw_identity.member_of(o,k.principal_id)
    and tw_identity.stage_access_v1(task,k.principal_id)=2
    and (manager or assignee=a or (k.principal_id=a and (assignee is null or (result->'cases'->0->>'takeover')::boolean)))
  ),'[]') else '[]'::jsonb end,
  'history',case when can_act then coalesce((select jsonb_agg(jsonb_build_object('seq',h.sequence_no,'time',h.changed_at,
    'actor',h.actor_id,'from',h.previous_id,'to',h.handler,'reason',h.reason) order by h.sequence_no desc)
   from (select * from tw_identity.task_history_v1 where submission_id=one_id and org_id=o and group_id=g order by sequence_no desc limit 30) h),'[]') else '[]'::jsonb end);
 end if;
 return result;
end $$;
revoke all on function tw_identity.queue_fields_v1(uuid,uuid,int),tw_identity.queue_page_v1(uuid,uuid,uuid,jsonb,jsonb) from public,anon,authenticated,service_role;

select pg_temp.queue_patch('group_dashboard_v1',$o$'takeover','stage_access'$o$,$n$'takeover','stage_access','queue','queue_title'$n$);
select pg_temp.queue_patch('group_dashboard_v1',$o$ if cmd<>'read' then
  if p_input$o$,$n$ if cmd='queue' then
  info:=tw_identity.group_directory_summary(o,g,a);
  if info->>'status'='archived' or info->>'myRole' is null then raise exception 'Unavailable' using errcode='42501';end if;
  return tw_identity.queue_page_v1(o,g,a,info,p_input);
 end if;
 if cmd<>'read' then
  if p_input$n$);
select pg_temp.queue_patch('group_dashboard_v1',$o$if cmd='stage_access' then$o$,$n$if cmd='queue_title' then
  select max(version) into ver from tw_identity.intake_rule_versions where org_id=o and group_id=g;
  if role_name is distinct from 'Owner' or ver is null or ver is distinct from (p_input->>'version')::int or not (p_input ? 'field')
   then raise exception 'Title unavailable' using errcode='42501';end if;
  if p_input->>'field' is null then
   delete from tw_identity.queue_titles_v1 where org_id=o and group_id=g and version=ver;
  else
   if not exists(select from tw_identity.queue_fields_v1(o,g,ver) where item=(p_input->>'field')::uuid)
    then raise exception 'Invalid field' using errcode='22023';end if;
   insert into tw_identity.queue_titles_v1 values(o,g,ver,(p_input->>'field')::uuid)
    on conflict(org_id,group_id,version) do update set item_id=excluded.item_id;
  end if;
  update tw_identity.groups set revision=revision+1 where org_id=o and id=g returning revision into rev;
  insert into tw_identity.audit(actor_id,org_id,target_id,event,group_revision) values(a,o,g,'group_title_updated',rev);
 elsif cmd='stage_access' then$n$);
select pg_temp.queue_patch('group_dashboard_v1',$o$if (p_input->>'sequence')::int is distinct$o$,$n$if job.handler=target or length(coalesce(p_input->>'reason',''))>300
    or (job.handler is not null and coalesce(p_input->>'reason','') !~ '[^[:space:]]')
    then raise exception 'Provide a handoff reason and different handler' using errcode='22023';end if;
  if (p_input->>'caseRevision')::int is distinct from s.revision or (p_input->>'sequence')::int is distinct$n$);
select pg_temp.queue_patch('group_dashboard_v1',$o$values(a,o,s.id,target,'group_case_assigned',rev);$o$,$n$values(a,o,s.id,target,'group_case_assigned',rev);
  insert into tw_identity.task_history_v1(org_id,group_id,submission_id,sequence_no,actor_id,previous_id,handler,reason)
   values(o,g,s.id,coalesce(job.sequence_no,0)+1,a,job.handler,target,nullif(btrim(p_input->>'reason'),''));$n$);
