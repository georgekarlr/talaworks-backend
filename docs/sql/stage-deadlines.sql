-- Apply after application-email-verification and the submission queue.
set local lock_timeout='4s';

-- Append-only history. Each receipt uses the rule in force when it was submitted.
create table tw_identity.stage_deadlines_v1(
 org_id uuid not null,group_id uuid not null,stage_key text not null,
 effective_at timestamptz not null default clock_timestamp(),rule jsonb not null,
 primary key(org_id,group_id,stage_key,effective_at),foreign key(org_id,group_id) references tw_identity.groups(org_id,id)
);
alter table tw_identity.stage_deadlines_v1 enable row level security;
revoke all on tw_identity.stage_deadlines_v1 from public,anon,authenticated,service_role;

create function tw_identity.deadline_stages_v1(o uuid,g uuid,v int)
 returns table(stage_key text,label text,position_no bigint)
 language sql stable set search_path='' as $$
 with forms as (
  select f->>'stage' k,f->>'title' title,idx
  from tw_identity.intake_rule_versions r,
   lateral jsonb_array_elements(r.interactive_definition->'forms') with ordinality x(f,idx)
  where r.org_id=o and r.group_id=g and r.version=v
 )
 select k,string_agg(title,' / ' order by idx),min(idx) from forms where k is not null group by k
 union all select 'default','Application',1 where not exists(select from forms where k is not null)
$$;

create function tw_identity.save_deadline_v1(o uuid,g uuid,v int,k text,p jsonb)
 returns void language plpgsql set search_path='' as $$
declare d text;
begin
 if v is null or v is distinct from (select max(version) from tw_identity.intake_rule_versions where org_id=o and group_id=g)
  or not exists(select from tw_identity.deadline_stages_v1(o,g,v) t where t.stage_key=k)
  then raise exception 'Refresh stage' using errcode='40001';end if;
 if jsonb_typeof(p) is distinct from 'object' or
    p-array['days','week','holidays','pause','remind','escalate']<>'{}'::jsonb or
    jsonb_typeof(p->'days') is distinct from 'number' or (p->>'days') !~ '^[0-9]{1,3}$' or (p->>'days')::int>365 or
    jsonb_typeof(p->'pause') is distinct from 'boolean' or
    jsonb_typeof(p->'week') is distinct from 'array' or jsonb_array_length(p->'week') not between 1 and 7 or
    exists(select from jsonb_array_elements(p->'week') wd where jsonb_typeof(wd)<>'number' or wd::text !~ '^[1-7]$') or
    jsonb_typeof(p->'holidays') is distinct from 'array' or jsonb_array_length(p->'holidays')>100 or
    not p ?& array['remind','escalate'] or
    (p->'remind'<>'null' and (jsonb_typeof(p->'remind')<>'number' or (p->>'remind') !~ '^[0-9]{1,2}$' or (p->>'remind')::int>30)) or
    (p->'escalate'<>'null' and (jsonb_typeof(p->'escalate')<>'number' or (p->>'escalate') !~ '^[1-9][0-9]?$' or (p->>'escalate')::int>30))
  then raise exception 'Invalid processing rule' using errcode='22023';end if;
 for d in select jsonb_array_elements_text(p->'holidays') loop
  if d is null or d !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or d::date::text<>d then
   raise exception 'Invalid holiday' using errcode='22023';end if;
 end loop;
 insert into tw_identity.stage_deadlines_v1(org_id,group_id,stage_key,rule) values(o,g,k,p);
end $$;

-- Count complete local calendar dates, starting the day after submission.
-- A correction request excludes its opening date up to (but excluding) the reply date.
create function tw_identity.processing_due_v1(started date,p jsonb,pauses datemultirange)
 returns date language plpgsql immutable set search_path='' as $$
declare d date:=started; remaining int:=(p->>'days')::int; until_date date;
begin
 while remaining>0 loop
  d:=d+1;
  if pauses @> d then
   select upper(period) into until_date from unnest(pauses) period where period @> d;
   if until_date is null then return null;end if;
   d:=until_date;
  end if;
  if (p->'week') @> to_jsonb(extract(isodow from d)::int) and not ((p->'holidays') ? to_char(d,'YYYY-MM-DD')) then
   remaining:=remaining-1;
  end if;
 end loop;
 return d;
end $$;

create function tw_identity.processing_clock_v1(s tw_identity.data_submissions)
 returns jsonb language plpgsql stable set search_path='' as $$
declare p jsonb; k text; due date; today date:=(statement_timestamp() at time zone 'Asia/Manila')::date;
 pauses datemultirange:='{}';waiting boolean;
begin
 if s.status<>'submitted' or s.submitted_at is null or
  not exists(select from tw_identity.stage_deadlines_v1 where org_id=s.org_id and group_id=s.group_id and effective_at<=s.submitted_at)
  then return null;end if;
 if exists(select from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state not in ('received','in_review'))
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

create function tw_identity.public_clock_v1(clock_data jsonb) returns jsonb language sql immutable set search_path='' as $$
 select clock_data-'reminder'-'escalation'
$$;
revoke all on function tw_identity.deadline_stages_v1(uuid,uuid,int),tw_identity.save_deadline_v1(uuid,uuid,int,text,jsonb),
 tw_identity.processing_due_v1(date,jsonb,datemultirange),tw_identity.processing_clock_v1(tw_identity.data_submissions),
 tw_identity.public_clock_v1(jsonb) from public,anon,authenticated,service_role;

-- Keep existing access, version, confirmation and pagination checks intact.
-- Fail the migration if a prior procedure has changed unexpectedly.
create function pg_temp.add_deadline(n text,needle text,replacement text) returns void language plpgsql as $$
declare original text;
begin
 select pg_get_functiondef(oid) into strict original from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(original,needle))<>2 then raise exception 'Check deadline integration in %',n;end if;
 execute replace(original,needle,replacement);
end $$;
select pg_temp.add_deadline('group_dashboard_v1',$old$'stage_access','queue','queue_title')$old$,$new$'stage_access','queue','queue_title','deadlines')$new$);
select pg_temp.add_deadline('group_dashboard_v1',$old$ if cmd='queue_title' then$old$,$new$ if cmd='deadlines' then
  if role_name is distinct from 'Owner' then raise exception 'Owner required' using errcode='42501';end if;
  perform tw_identity.save_deadline_v1(o,g,(p_input->>'version')::int,p_input->>'stage',p_input->'rule');
  update tw_identity.groups set revision=revision+1 where org_id=o and id=g returning revision into rev;
  insert into tw_identity.audit(actor_id,org_id,target_id,event,group_revision) values(a,o,g,'group_deadline_updated',rev);
 elsif cmd='queue_title' then$new$);
select pg_temp.add_deadline('queue_page_v1',$old$'done','progress')$old$,$new$'done','progress','overdue')$new$);
select pg_temp.add_deadline('queue_page_v1',$old$select s.id,s.receipt_id$old$,$new$select tw_identity.public_clock_v1(tw_identity.processing_clock_v1(s)) as clock_data,s.id,s.receipt_id$new$);
select pg_temp.add_deadline('queue_page_v1',$old$case bucket when 'mine'$old$,$new$case bucket when 'overdue' then clock_data->>'state'='overdue' when 'mine'$new$);
select pg_temp.add_deadline('queue_page_v1',$old$'maxStage',coalesce$old$,$new$'overdue',count(*) filter(where clock_data->>'state'='overdue'),'maxStage',coalesce$new$);
select pg_temp.add_deadline('queue_page_v1',$old$'revision',x.revision,'title'$old$,$new$'deadline',x.clock_data,'revision',x.revision,'title'$new$);
select pg_temp.add_deadline('queue_page_v1',$old$result:=result||jsonb_build_object('titleField'$old$,$new$result:=result||jsonb_build_object('targets',(
   select jsonb_agg(jsonb_build_object('key',t.stage_key,'label',t.label,'rule',
    (select d.rule from tw_identity.stage_deadlines_v1 d where d.org_id=o and d.group_id=g and d.stage_key=t.stage_key
     order by effective_at desc limit 1)) order by t.position_no)
    from tw_identity.deadline_stages_v1(o,g,ver) t),
    'titleField'$new$);
select pg_temp.add_deadline('case_activity_v1',$old$'canSend',allowed,'activeId'$old$,$new$'deadline',tw_identity.public_clock_v1(tw_identity.processing_clock_v1(r)),'canSend',allowed,'activeId'$new$);
select pg_temp.add_deadline('notice_feed_v1',$old$select b.rec,b.mine,s.id$old$,$new$select b.rec,b.mine,b.preset,b.lvl,tw_identity.processing_clock_v1(b.rec) as clock_data,s.id$new$);
select pg_temp.add_deadline('notice_feed_v1',$old$   select e.created_at,'decisions'$old$,$new$   select greatest(c.submitted_at,notice.when_at),case when c.mine then 'applications' else 'assignments' end,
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
   select e.created_at,'decisions'$new$);
select pg_temp.add_deadline('database_quota_scope_v1',$old$'queue_titles_v1','stage_limits_v1'$old$,$new$'stage_deadlines_v1','queue_titles_v1','stage_limits_v1'$new$);
select pg_temp.add_deadline('account_database_quota_v1',$old$'queue_titles_v1','stage_limits_v1'$old$,$new$'stage_deadlines_v1','queue_titles_v1','stage_limits_v1'$new$);
create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.stage_deadlines_v1
 for each row execute function tw_identity.account_database_quota_v1();
create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.stage_deadlines_v1
 for each statement execute function tw_identity.deny_unmetered_database_truncate_v1();
notify pgrst,'reload schema';
