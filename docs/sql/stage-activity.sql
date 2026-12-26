-- Apply after connected outcomes. Use the same transaction as the output migration.
set local lock_timeout='4s';
create table tw_identity.stage_visits_v1(
 org_id uuid not null,
 source_id uuid primary key references tw_identity.data_submissions(id),
 child_id uuid unique not null references tw_identity.data_submissions(id) deferrable initially deferred,
 entry_id uuid not null,check(source_id<>child_id)
);
create table tw_identity.case_messages_v1(
 id bigint generated always as identity primary key,
 org_id uuid not null, submission_id uuid not null references tw_identity.data_submissions(id),
 author_id uuid not null, audience text not null check(audience in ('applicant','staff','correction','corrected')),
 body text not null check(length(body) between 1 and 1000), sent_at timestamptz not null default clock_timestamp(),
 request_id uuid not null,unique(author_id,request_id)
);
create index case_messages_page_v1 on tw_identity.case_messages_v1(submission_id,id desc);
alter table tw_identity.stage_visits_v1 enable row level security;
alter table tw_identity.case_messages_v1 enable row level security;
revoke all on tw_identity.stage_visits_v1,tw_identity.case_messages_v1 from public,anon,authenticated,service_role;

-- Exact predecessor checks. Never overwrite a changed policy silently.
create function pg_temp.tw_edit_stage(fn regprocedure, fragment text, replacement text)
returns void language plpgsql as $$
declare src text:=pg_get_functiondef(fn);
begin
 if cardinality(string_to_array(src,fragment))<>2 then raise exception 'Unexpected predecessor %',fn; end if;
 execute replace(src,fragment,replacement);
end $$;
do $ledger$
declare t text;f regprocedure;
begin
 if to_regprocedure('tw_identity.account_database_quota_v1()') is null then return;end if;
 foreach f in array array['tw_identity.database_quota_scope_v1(text,jsonb)'::regprocedure,'tw_identity.account_database_quota_v1()'::regprocedure] loop
  perform pg_temp.tw_edit_stage(f,$a$'group_connections_v1','connected_visits_v1'$a$,$a$'stage_visits_v1','case_messages_v1','group_connections_v1','connected_visits_v1'$a$);
 end loop;
 foreach t in array array['stage_visits_v1','case_messages_v1'] loop
  execute format('create trigger zz_database_quota_v1 after insert or update or delete on tw_identity.%I for each row execute function tw_identity.account_database_quota_v1()',t);
  execute format('create trigger zz_database_quota_no_truncate_v1 before truncate on tw_identity.%I for each statement execute function tw_identity.deny_unmetered_database_truncate_v1()',t);
 end loop;
end $ledger$;

do $stage$
declare f regprocedure:='tw_identity.validate_outcome_v1(uuid,uuid,jsonb,boolean)'::regprocedure;
begin
 perform pg_temp.tw_edit_stage(f,$a$'next','connection']$a$,$a$'next','connection','checkpoint','message','delivery']$a$);
 perform pg_temp.tw_edit_stage(f,$a$if not live then return;end if;
 if f->>'fallback'<>'review'$a$,$b$if (p ? 'message' and (jsonb_typeof(p->'message')<>'string' or length(p->>'message')>500))
  or (p ? 'delivery' and coalesce(p->>'delivery','') not in ('status_only','optional_files','required_files'))
  or (role_name='information' and coalesce(p->>'delivery','status_only')<>'status_only')
  or (p ? 'checkpoint' and jsonb_typeof(p->'checkpoint')<>'boolean')
  or (p->>'checkpoint'='true' and nxt<>'finish') then raise exception 'Invalid stage outcome' using errcode='22023'; end if;
 if not live then return;end if;
 if coalesce(p->>'checkpoint','false')<>'true' and f->>'fallback'<>'review'$b$);

 -- A visit begins at its own pinned entry. Earlier answers and attachments stay on the original receipt.
 f:='tw_identity.flow_walk_v1(jsonb,uuid,jsonb,text,boolean)'::regprocedure;
 perform pg_temp.tw_edit_stage(f,$a$begin
 if jsonb_typeof(vals)$a$,$b$entry text; following text;
begin
 select v.entry_id::text into entry from tw_identity.stage_visits_v1 v where v.child_id=sid;
 target:=coalesce(entry,target);
 if jsonb_typeof(vals)$b$);
 perform pg_temp.tw_edit_stage(f,$a$exit when target='review';$a$,$b$if target<>'review' and f->'outcome'->>'checkpoint'='true' then
   following:=target; target:='review';
  end if;
  exit when target='review';$b$);
 perform pg_temp.tw_edit_stage(f,$a$'slots',docs);$a$,$b$'slots',docs)
  ||case when following is not null then jsonb_build_object('nextForm',following) else '{}'::jsonb end
  ||case when entry is not null then jsonb_build_object('entry',entry) else '{}'::jsonb end;$b$);
 f:='tw_identity.flow_record_v1()'::regprocedure;
 perform pg_temp.tw_edit_stage(f,$a$flow->'forms'->0->>'id',false);$a$,$b$coalesce((select entry_id::text from tw_identity.stage_visits_v1 where child_id=new.id),flow->'forms'->0->>'id'),false);$b$);
 perform pg_temp.tw_edit_stage(f,$a$flow->'forms'->0->>'title'$a$,$b$(select x->>'title' from jsonb_array_elements(flow->'forms') x where x->>'id'=new.interactive_state->>'screen')$b$);
 f:='tw_identity.flow_command_v1(jsonb)'::regprocedure;
 perform pg_temp.tw_edit_stage(f,$a$if progress->'path'<>prev->'path'$a$,$b$if progress->'nextForm' is distinct from prev->'nextForm' or progress->'path'<>prev->'path'$b$);
 perform pg_temp.tw_edit_stage(f,$a$perform tw_identity.data_repeat_check(o,g,a,v.repeat_policy);$a$,$b$if not exists(select 1 from tw_identity.stage_visits_v1 where child_id=r.id) then perform tw_identity.data_repeat_check(o,g,a,v.repeat_policy);end if;$b$);
 -- The first submission still checks repeat policy. Only a server-created continuation has this link.
 for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname='tw_identity' and p.proname in ('data_draft_command','file_draft_command') loop
  perform pg_temp.tw_edit_stage(f,$a$perform tw_identity.data_repeat_check(org,grp,a,v.repeat_policy);$a$,$b$if not exists(select 1 from tw_identity.stage_visits_v1 where child_id=r.id) then perform tw_identity.data_repeat_check(org,grp,a,v.repeat_policy);end if;$b$);
 end loop;
 if to_regprocedure('tw_identity.intake_admit_v1()') is not null then
  perform pg_temp.tw_edit_stage('tw_identity.intake_admit_v1()'::regprocedure,$a$if new.status='submitted' and policy.maximum is not null then$a$,
   $b$if new.status='submitted' and policy.maximum is not null and not exists(select 1 from tw_identity.stage_visits_v1 where child_id=new.id) then$b$);
 end if;
end $stage$;

-- A continuation creates a blank draft only. Each later file transfer still requires its own signed storage scope.
create function tw_identity.visit_file_draft_v1(o uuid,g uuid,ver integer) returns uuid
language plpgsql security definer set search_path='' as $$
declare v tw_identity.intake_rule_versions%rowtype; a uuid:=tw_identity.actor(); key uuid;
begin
 perform tw_identity.require_data_intake();
 if a is null or not tw_identity.native_applicant_eligible(o,g) then raise exception 'Unavailable' using errcode='42501';end if;
 select x.* into strict v from tw_identity.intake_rule_versions x
  join tw_identity.attachment_rule_versions ar on ar.org_id=x.org_id and ar.group_id=x.group_id and ar.rule_version=x.version
  join tw_identity.group_attachment_plans gp on gp.org_id=o and gp.group_id=g and gp.mode=ar.mode and gp.slots=ar.slots and gp.destination_id=ar.destination_id
  where x.org_id=o and x.group_id=g and x.version=ver and tw_identity.destination_accepts_new_files(ar.destination_id)
  and not exists(select 1 from tw_identity.intake_rule_versions where org_id=o and group_id=g and version>ver);
 perform tw_identity.data_repeat_check(o,g,a,v.repeat_policy);
 insert into tw_identity.data_submissions(org_id,group_id,applicant_id,rule_version,creation_key)
  values(o,g,a,ver,gen_random_uuid()) returning id into key;
 return key;
end $$;
revoke all on function tw_identity.visit_file_draft_v1(uuid,uuid,integer) from public,anon,authenticated,service_role;
do $visit$
begin
 perform pg_temp.tw_edit_stage('tw_identity.connected_outcomes_v1(jsonb)'::regprocedure,
  $a$(tw_identity.file_create_draft(o,c.target_id,c.target_version,gen_random_uuid())->>'submissionId')::uuid$a$,
  $b$tw_identity.visit_file_draft_v1(o,c.target_id,c.target_version)$b$);
end $visit$;

create function tw_identity.case_corrections_v1() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if (new.interactive_state ? 'request') is distinct from (old.interactive_state ? 'request') then
  insert into tw_identity.case_messages_v1(org_id,submission_id,author_id,audience,body,request_id)
  values(new.org_id,new.id,tw_identity.actor(),case when new.interactive_state ? 'request' then 'correction' else 'corrected' end,
   coalesce(new.interactive_state->>'request','Corrected answers submitted.'),gen_random_uuid());
 end if;
 return new;
end $$;
create trigger case_corrections after update on tw_identity.data_submissions for each row
 when(old.status='submitted' and new.status='submitted' and new.interactive_state is not null)
 execute function tw_identity.case_corrections_v1();

-- The applicant sees linked group visits. Staff history never crosses a group boundary.
create function tw_identity.case_activity_v1(p_input jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare
 a uuid:=tw_identity.actor();o uuid:=(p_input->>'organizationId')::uuid;g uuid:=(p_input->>'groupId')::uuid;
 sid uuid:=(p_input->>'submissionId')::uuid;cmd text:=p_input->>'action';rid uuid:=(p_input->>'requestId')::uuid;
 body_text text:=btrim(p_input->>'body'); cursor_id bigint:=(p_input->>'before')::bigint;
 r tw_identity.data_submissions%rowtype; child tw_identity.data_submissions%rowtype; w tw_identity.data_case_workflow%rowtype;
 rules tw_identity.intake_rule_versions%rowtype;role_name text;mine boolean;allowed boolean;ok boolean;
 next_form text;next_title text;child_key uuid;policy jsonb;history jsonb;timeline jsonb;
 newest uuid; active boolean;target_group text;next_status text;app_ids uuid[];old_message tw_identity.case_messages_v1%rowtype;
begin
 if a is null or o is null or g is null or sid is null or coalesce(cmd,'') not in ('read','send','continue')
  or jsonb_typeof(p_input) is distinct from 'object' or octet_length(p_input::text)>7500
  or p_input-array['action','organizationId','groupId','submissionId','requestId','expectedRevision','body','before','confirm']<>'{}'::jsonb
 then raise exception 'Invalid command' using errcode='22023';end if;
 perform tw_identity.require_data_intake();
 perform tw_identity.require_data_processing();
 if cmd<>'read' then
  perform 1 from tw_identity.organizations where id=o and status='active' for update;
  if not found or not exists(select 1 from tw_billing_private.annual_term_v1(o)) then raise exception 'Unavailable' using errcode='42501';end if;
  perform 1 from tw_identity.groups where org_id=o and id=g and status<>'archived' for update;
  if not found or cursor_id is not null then raise exception 'Unavailable' using errcode='42501';end if;
  perform 1 from tw_identity.data_submissions where id=sid and org_id=o and group_id=g for update;
 end if;
 select * into r from tw_identity.data_submissions where id=sid and org_id=o and group_id=g and status in ('draft','submitted');
 if not found then raise exception 'Unavailable' using errcode='42501';end if;
 mine:=a=r.applicant_id;
 if not mine then
  if r.status<>'submitted' then raise exception 'Unavailable' using errcode='42501';end if;
  perform tw_identity.data_staff_detail(o,g,sid);
  role_name:=tw_identity.data_staff_role(o,g,a);
  if role_name is null or role_name not in ('Owner','Manager','Approver','Processor','Viewer') then raise exception 'Unavailable' using errcode='42501';end if;
 end if;
 select name,status<>'archived' into strict target_group,active from tw_identity.groups where org_id=o and id=g;
 select * into w from tw_identity.data_case_workflow where submission_id=sid;
 policy:=tw_identity.outcome_for_v1(r);
 ok:=coalesce(r.status='submitted' and (w.decision='approved' or
  (w.state='closed' and w.decision is null and policy->>'role'='information')),false);
 next_form:=r.interactive_state->>'nextForm';
 select s.* into child from tw_identity.stage_visits_v1 v join tw_identity.data_submissions s on s.id=v.child_id
  where v.source_id=sid and s.org_id=o and s.group_id=g and s.applicant_id=r.applicant_id;
 if child.status in ('submitted','draft') then child_key:=child.id;next_status:=child.status;end if;
 if next_form is not null and ok then
  select f->>'title' into strict next_title from tw_identity.intake_rule_versions v,lateral jsonb_array_elements(v.interactive_definition->'forms') f
  where v.org_id=o and v.group_id=g and v.version=r.rule_version and f->>'id'=next_form;
 end if;
 if cmd='continue' then
  if not mine or not ok or next_form is null or p_input->'confirm' is distinct from 'true'::jsonb
    or policy->>'checkpoint' is distinct from 'true' then raise exception 'Stage unavailable' using errcode='42501';end if;
  if child_key is null then
   if r.revision is distinct from (p_input->>'expectedRevision')::int or rid is null or
    exists(select 1 from tw_identity.output_receipts where submission_id=sid and acknowledged_at is null)
    or exists(select 1 from tw_identity.data_submissions where org_id=o and group_id=g and applicant_id=a and (status='draft' or creation_key=rid))
   then raise exception 'Refresh stage' using errcode='40001';end if;
   if exists(select 1 from tw_identity.attachment_rule_versions where org_id=o and group_id=g and rule_version=r.rule_version) then
    -- This creates metadata only. Binary requests separately verify the live manifest and destination.
    select v.* into strict rules from tw_identity.intake_rule_versions v
     join tw_identity.attachment_rule_versions ar on ar.org_id=v.org_id and ar.group_id=v.group_id and ar.rule_version=v.version
     join tw_identity.group_attachment_plans gp on gp.org_id=o and gp.group_id=g and gp.mode=ar.mode and gp.slots=ar.slots and gp.destination_id=ar.destination_id
     where v.org_id=o and v.group_id=g and v.version=r.rule_version and tw_identity.destination_accepts_new_files(ar.destination_id)
      and not exists(select 1 from tw_identity.intake_rule_versions where org_id=o and group_id=g and version>r.rule_version);
   else rules:=tw_identity.data_rule_for_applicant(o,g);end if;
   if rules.version is distinct from r.rule_version or not tw_identity.native_applicant_eligible(o,g) then
    raise exception 'Version unavailable' using errcode='40001';end if;
   child_key:=gen_random_uuid();next_status:='draft';
   insert into tw_identity.stage_visits_v1(org_id,source_id,child_id,entry_id) values(o,sid,child_key,next_form::uuid)
    on conflict(source_id) do update set child_id=excluded.child_id;
   insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key) values(child_key,o,g,a,r.rule_version,rid);
   insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,o,'stage_continued',sid);
  end if;
 end if;
 -- Index probes in both directions, at most 12 ordered forms per group and one connected group.
 with recursive family(id) as (
  select sid union
  select s.id from family f cross join lateral (
   select child_id as other from tw_identity.stage_visits_v1 where source_id=f.id
   union all select source_id from tw_identity.stage_visits_v1 where child_id=f.id
   union all select child_id from tw_identity.connected_visits_v1 where mine and source_id=f.id
   union all select source_id from tw_identity.connected_visits_v1 where mine and child_id=f.id
  ) e join tw_identity.data_submissions s on s.id=e.other and s.org_id=o and s.applicant_id=r.applicant_id
   and (mine or s.group_id=g) and (s.status='submitted' or (mine and s.status='draft'))
 )
 select array_agg(s.id order by s.created_at desc nulls last,s.id) into app_ids
 from family f join tw_identity.data_submissions s on s.id=f.id;
 select s.id into newest from tw_identity.data_submissions s where s.id=any(app_ids) and s.status='submitted'
  order by s.submitted_at desc nulls last,s.created_at desc nulls last,s.id limit 1;
 allowed:=coalesce(r.status='submitted' and sid=newest and active and (mine or role_name in ('Owner','Manager','Approver','Processor'))
  and w.state is distinct from 'closed' and not exists(select 1 from tw_identity.connected_visits_v1 v
   join tw_identity.data_submissions c on c.id=v.child_id where v.source_id=sid and c.status='submitted'),false);
 if cmd='send' then
  if rid is null or body_text is null or length(body_text) not between 1 and 1000 or body_text !~ '[^[:space:]]'
   or jsonb_typeof(p_input->'body') is distinct from 'string' then raise exception 'Message required' using errcode='22023';end if;
  select * into old_message from tw_identity.case_messages_v1 where author_id=a and request_id=rid;
  if found then
   if old_message.submission_id<>sid or old_message.body<>body_text then raise exception 'Message conflict' using errcode='40001';end if;
  else
   if not allowed then raise exception 'Read only' using errcode='42501';end if;
   if r.revision is distinct from (p_input->>'expectedRevision')::int then raise exception 'Refresh case' using errcode='40001';end if;
   insert into tw_identity.case_messages_v1(org_id,submission_id,author_id,audience,body,request_id)
    values(o,sid,a,case when mine then 'applicant' else 'staff' end,body_text,rid);
   insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,o,'case_message_sent',sid);
  end if;
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',m.id::text,'submissionId',m.submission_id,
  'kind',m.audience,'own',m.author_id=a,'text',m.body,'time',m.sent_at) order by m.id),'[]') into history
 from (select * from tw_identity.case_messages_v1 where submission_id=any(app_ids) and org_id=o
  and (cursor_id is null or id<cursor_id) order by id desc limit 25) m;
 select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'group',gr.name,'title',coalesce(f->>'title','Application'),
  'state',coalesce(c.state,s.status),'time',coalesce(s.submitted_at,s.created_at)) order by s.created_at,s.id),'[]') into timeline
 from tw_identity.data_submissions s join tw_identity.groups gr on gr.org_id=o and gr.id=s.group_id
 left join tw_identity.data_case_workflow c on c.submission_id=s.id
 left join tw_identity.intake_rule_versions v on v.org_id=o and v.group_id=s.group_id and v.version=s.rule_version
 left join lateral jsonb_array_elements(v.interactive_definition->'forms') f on f->>'id'=s.interactive_state->'path'->>-1
 where s.id=any(app_ids);
 return jsonb_build_object('organizationId',o,'groupId',g,'submissionId',sid,'revision',r.revision,
  'canSend',allowed,'activeId',newest,'group',target_group,'messages',history,'visits',timeline,
  'before',case when jsonb_array_length(history)=25 then history->0->>'id' end,
  'success',ok,'message',case when ok then coalesce(policy->>'message','') else '' end,
  'next',next_title,'childId',case when mine or next_status='submitted' then child_key end,
  'childStatus',case when mine or next_status='submitted' then next_status end,
  'ready',coalesce(mine and ok and next_title is not null and tw_identity.native_applicant_eligible(o,g) and
    not exists(select 1 from tw_identity.intake_rule_versions where org_id=o and group_id=g and version>r.rule_version)
    and not exists(select 1 from tw_identity.output_receipts where submission_id=sid and acknowledged_at is null),false));
end $$;
create function public.tw_case_activity_v1(p_input jsonb) returns jsonb language sql set search_path='' as $$
 select tw_identity.case_activity_v1(p_input)
$$;
revoke all on function tw_identity.case_corrections_v1(),tw_identity.case_activity_v1(jsonb),public.tw_case_activity_v1(jsonb) from public,anon,authenticated,service_role;
grant execute on function tw_identity.case_activity_v1(jsonb),public.tw_case_activity_v1(jsonb) to authenticated;
notify pgrst,'reload schema';
