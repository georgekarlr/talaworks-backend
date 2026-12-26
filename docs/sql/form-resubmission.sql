-- Apply in one transaction after the live revision, stage and queue migrations.
-- Past publications do not retroactively put existing cases on hold.
set local lock_timeout='4s';
alter table tw_identity.live_revisions_v1 add column refresh_pending boolean not null default false;
alter table tw_identity.live_revisions_v1 alter column refresh_pending set default true;
alter table tw_identity.data_submissions
 add column replaces_id uuid references tw_identity.data_submissions(id),
 add column update_requested_version int,
 add constraint updated_form_forward check (update_requested_version is null or
   (status='submitted' and update_requested_version>rule_version));
create unique index submission_replacement_v1 on tw_identity.data_submissions(replaces_id)
 where replaces_id is not null and status in ('draft','submitted');

-- Only live publications made while the receipt was pending qualify. A draft
-- or a continuation submitted later still follows its own pinned version.
create function tw_identity.update_target_v1(s tw_identity.data_submissions) returns integer
language sql stable set search_path='' as $$
 select v.version from tw_identity.intake_rule_versions v
 join tw_identity.live_revisions_v1 l using(org_id,group_id,version)
 where s.status='submitted' and s.interactive_state is not null
 and v.org_id=s.org_id and v.group_id=s.group_id and v.version>s.rule_version
 and v.version=(select max(version) from tw_identity.intake_rule_versions where org_id=s.org_id and group_id=s.group_id)
 and l.refresh_pending and s.rule_version>=l.first_version and v.interactive_definition is not null
 and v.published_at>=s.submitted_at
$$;

create function tw_identity.awaiting_update_v1(s tw_identity.data_submissions) returns boolean
language sql stable set search_path='' as $$
 select s.update_requested_version is not null or
  (tw_identity.update_target_v1(s) is not null and not exists(
   select 1 from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state<>'received'))
$$;

-- The staff member may choose to continue the original review until sending
-- an update. Keep pending file operations reachable for reconciliation.
create function tw_identity.form_update_info_v1(s tw_identity.data_submissions,a uuid) returns jsonb
language plpgsql stable set search_path='' as $$
declare
 result jsonb:='{}'; old_row tw_identity.data_submissions%rowtype; child tw_identity.data_submissions%rowtype;
 mine boolean:=s.applicant_id=a; target int; phase text; issue text;
begin
 if s.replaces_id is not null then
  select * into old_row from tw_identity.data_submissions x where x.id=s.replaces_id and x.status='submitted'
   and x.org_id=s.org_id and x.group_id=s.group_id and x.applicant_id=s.applicant_id;
  if found and (mine or tw_identity.stage_access_v1(old_row,a)>0) then
   result:=jsonb_build_object('originalId',old_row.id);
  end if;
 end if;
 if s.status<>'submitted' then return result;end if;
 target:=coalesce(tw_identity.update_target_v1(s),s.update_requested_version);
 if target is null then return result;end if;
 if tw_identity.awaiting_update_v1(s) then
  phase:='required';
  select * into child from tw_identity.data_submissions x where x.replaces_id=s.id
   and x.org_id=s.org_id and x.group_id=s.group_id and x.applicant_id=s.applicant_id and x.status in ('draft','submitted');
  if child.status='submitted' then phase:='replaced';
  elsif mine and child.id is null then
   if not tw_identity.native_applicant_eligible(s.org_id,s.group_id) then issue:='intake';
   elsif exists(select 1 from tw_identity.data_submissions x where x.group_id=s.group_id and x.applicant_id=a and x.status='draft')
    then issue:='other_draft';end if;
  end if;
  if child.id is not null then
   if mine or (child.status='submitted' and tw_identity.stage_access_v1(child,a)>0) then
    result:=result||jsonb_build_object('updatedId',child.id);
    target:=child.rule_version;
   end if;
  end if;
 elsif not mine and tw_identity.stage_access_v1(s,a)=2 and
  tw_identity.data_staff_role(s.org_id,s.group_id,a) in ('Owner','Manager','Processor','Approver') and
  exists(select 1 from tw_identity.data_case_workflow where submission_id=s.id and state='in_review' and decision is null) and
  exists(select 1 from tw_identity.groups where org_id=s.org_id and id=s.group_id and status<>'archived') then
  phase:='available';
  if exists(select from tw_identity.approval_output_drafts d join tw_identity.approval_output_reservations r on r.draft_id=d.id
    where d.submission_id=s.id and r.released_at is null) then issue:='outputs';
  elsif exists(select from tw_identity.document_edits_v1 e join tw_identity.attachment_reservations r
    on r.request_key=e.id and r.submission_id=s.id where e.switched_at is null and r.released_at is null) then issue:='transfers';end if;
 else return result;end if;
 return result||jsonb_strip_nulls(jsonb_build_object('phase',phase,'version',target,'issue',issue));
end $$;

-- The caller has authenticated the actor and locked organization, group and
-- source receipt in that order. Re-read capabilities under those locks.
create function tw_identity.continue_update_v1(s tw_identity.data_submissions,a uuid,p jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare
 info jsonb:=tw_identity.form_update_info_v1(s,a);
 wanted int:=(p->>'targetVersion')::int; rid uuid:=(p->>'requestId')::uuid;
 choice text:=p->>'updateForm'; new_id uuid; rules tw_identity.intake_rule_versions%rowtype;
 read_input jsonb:=jsonb_build_object('action','read','organizationId',s.org_id,'groupId',s.group_id,'submissionId',s.id);
begin
 if p->>'action' is distinct from 'continue' or p->'confirm' is distinct from 'true'::jsonb or rid is null
  or p ?| array['before','body'] or jsonb_typeof(p->'targetVersion') is distinct from 'number'
  or s.status<>'submitted' or s.revision is distinct from (p->>'expectedRevision')::int or info ? 'issue'
  or wanted is null or wanted is distinct from (info->>'version')::int then
  raise exception 'Refresh this application' using errcode='40001';
 end if;
 if choice='send' and info->>'phase'='available' and a<>s.applicant_id then
  update tw_identity.data_submissions set update_requested_version=wanted,revision=revision+1,updated_at=now() where id=s.id;
  insert into tw_identity.case_messages_v1(org_id,submission_id,author_id,audience,body,request_id)
   values(s.org_id,s.id,a,'staff','Please complete the updated application form. Open this receipt to start a fresh form. Your previous answers and files remain here for reference.',rid);
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,s.org_id,'updated_form_sent',s.id);
  return tw_identity.case_activity_v1(read_input);
 elsif choice='start' and info->>'phase'='required' and a=s.applicant_id then
  new_id:=(info->>'updatedId')::uuid;
  if new_id is null then
   if exists(select from tw_identity.attachment_rule_versions where org_id=s.org_id and group_id=s.group_id and rule_version=wanted) then
    rules:=tw_identity.file_rule_for_applicant(s.org_id,s.group_id);
   else rules:=tw_identity.data_rule_for_applicant(s.org_id,s.group_id); end if;
   if rules.version is distinct from wanted or rules.interactive_definition is null or wanted<=s.rule_version
    then raise exception 'Form changed' using errcode='40001';end if;
   update tw_identity.data_submissions set update_requested_version=wanted
    where id=s.id and update_requested_version is null;
   -- Only this linked draft can skip the ordinary repeat check. The normal
   -- draft trigger starts at the first form with no answers or attachments.
   insert into tw_identity.data_submissions(org_id,group_id,applicant_id,rule_version,creation_key,replaces_id)
    values(s.org_id,s.group_id,a,wanted,rid,s.id) returning id into new_id;
   insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,s.org_id,'updated_form_started',s.id);
  end if;
  return tw_identity.case_activity_v1(read_input)||jsonb_build_object('childId',new_id,'childStatus','draft');
 end if;
 raise exception 'Update unavailable' using errcode='42501';
end $$;

revoke all on function tw_identity.update_target_v1(tw_identity.data_submissions),
 tw_identity.awaiting_update_v1(tw_identity.data_submissions),
 tw_identity.form_update_info_v1(tw_identity.data_submissions,uuid),
 tw_identity.continue_update_v1(tw_identity.data_submissions,uuid,jsonb)
 from public,anon,authenticated,service_role;

-- Preserve the current role, stage, ownership and revision checks. Refuse
-- deployment when a predecessor no longer has precisely one expected match.
create function pg_temp.tw_update_patch(n text,old_text text,new_text text) returns void language plpgsql as $$
declare src text;
begin
 select pg_get_functiondef(oid) into strict src from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(src,old_text))<>2 then raise exception 'Review predecessor %',n;end if;
 execute replace(src,old_text,new_text);
end $$;
select pg_temp.tw_update_patch('case_activity_v1',$old$'body','before','confirm']$old$,
$new$'body','before','confirm','updateForm','targetVersion']$new$);
select pg_temp.tw_update_patch('case_activity_v1',$old$if cmd='continue' then$old$,
$new$if p_input ?| array['updateForm','targetVersion'] then
  return tw_identity.continue_update_v1(r,a,p_input);
 end if;
 if cmd='continue' then$new$);
select pg_temp.tw_update_patch('case_activity_v1',$old$allowed:=coalesce(r.status='submitted' and sid=newest$old$,
$new$allowed:=coalesce(r.status='submitted' and not exists(select from tw_identity.data_submissions u where u.replaces_id=sid and u.status='submitted') and sid=newest$new$);
select pg_temp.tw_update_patch('flow_command_v1',$old$'requestedFiles','staffWorkspace']$old$,
$new$'requestedFiles','staffWorkspace','formUpdates']$new$);
select pg_temp.tw_update_patch('flow_command_v1',$old$if rev<>r.revision then$old$,
$new$if r.status='submitted' and tw_identity.awaiting_update_v1(r) then
  can_request:=false;
  if cmd<>'read' then raise exception 'Use the updated form' using errcode='40001';end if;
  progress:=progress-'request'-'requestedFiles';
 end if;
 if rev<>r.revision then$new$);
select pg_temp.tw_update_patch('flow_command_v1',$old$'progress',progress-'history','canRequest'$old$,
$new$'progress',(progress-'history')||case when p_input->'formUpdates'='true'::jsonb
   then jsonb_build_object('formUpdate',tw_identity.form_update_info_v1(r,a)) else '{}'::jsonb end,'canRequest'$new$);
select pg_temp.tw_update_patch('decision_permitted_v1',$old$if tw_identity.stage_access_v1(r,a)<>2 then$old$,
$new$if tw_identity.awaiting_update_v1(r) or tw_identity.stage_access_v1(r,a)<>2 then$new$);
select pg_temp.tw_update_patch('output_case_context',$old$if r.revision is distinct from p_case_revision then$old$,
$new$if tw_identity.awaiting_update_v1(r) or r.revision is distinct from p_case_revision then$new$);
select pg_temp.tw_update_patch('edit_permitted_v1',$old$s.status='submitted' and s.interactive_state ? 'request'$old$,
$new$s.status='submitted' and s.update_requested_version is null and s.interactive_state ? 'request'$new$);

-- A replacement is part of its existing application. Never relax repeat
-- policy for an unrelated create. After closure the original is historical.
do $repeat$
declare n text;
begin
 foreach n in array array['flow_command_v1','data_draft_command','file_draft_command'] loop
  perform pg_temp.tw_update_patch(n,
   'if not exists(select 1 from tw_identity.stage_visits_v1 where child_id=r.id) then perform tw_identity.data_repeat_check',
   'if r.replaces_id is null and not exists(select 1 from tw_identity.stage_visits_v1 where child_id=r.id) then perform tw_identity.data_repeat_check');
 end loop;
end $repeat$;
select pg_temp.tw_update_patch('data_repeat_check',$old$(p_policy='no_repeat' or w.state is distinct from 'closed')$old$,
$new$(p_policy='no_repeat' or (w.state is distinct from 'closed' and
  not exists(select from tw_identity.data_submissions u where u.replaces_id=r.id and u.status='submitted')))$new$);
select pg_temp.tw_update_patch('group_dashboard_v1',$old$if tw_identity.stage_access_v1(s,a)<>2 then$old$,
$new$if tw_identity.stage_access_v1(s,a)<>2 or exists(select from tw_identity.data_submissions u where u.replaces_id=s.id and u.status='submitted') then$new$);

-- Classify originals in the queue without recording a false decision or
-- exposing a replacement draft to staff. The new receipt gets its own task.
select pg_temp.tw_update_patch('queue_page_v1',$old$z.access_level<2 or s.applicant_id=a as read_only,$old$,
$new$z.access_level<2 or s.applicant_id=a or replacement.id is not null as read_only,
   replacement.id is not null as replaced,$new$);
select pg_temp.tw_update_patch('queue_page_v1',$old$case when w.state='closed' then 'done'$old$,
$new$case when replacement.id is not null or w.state='closed' then 'done'
    when tw_identity.awaiting_update_v1(s) then 'waiting'$new$);
select pg_temp.tw_update_patch('queue_page_v1',$old$coalesce(w.state,'received') in ('received','in_review') as pending,$old$,
$new$replacement.id is null and coalesce(w.state,'received') in ('received','in_review') as pending,
   tw_identity.awaiting_update_v1(s) as needs_update,$new$);
select pg_temp.tw_update_patch('queue_page_v1',$old$and delay_min>0 and tw_identity.takeover_ready_v1$old$,
$new$and replacement.id is null and delay_min>0 and tw_identity.takeover_ready_v1$new$);
select pg_temp.tw_update_patch('queue_page_v1',$old$from permitted z join tw_identity.data_submissions s on s.id=z.id$old$,
$new$from permitted z join tw_identity.data_submissions s on s.id=z.id
  left join tw_identity.data_submissions replacement on replacement.replaces_id=s.id and replacement.status='submitted'$new$);
select pg_temp.tw_update_patch('queue_page_v1',$old$'next',case when x.read_only$old$,
$new$'next',case when x.replaced then 'Replaced by updated form' when x.needs_update then 'Awaiting updated form' when x.read_only$new$);
select pg_temp.tw_update_patch('queue_page_v1',$old$can_act:=tw_identity.stage_access_v1(task,a)=2 and task.applicant_id<>a;$old$,
$new$can_act:=tw_identity.stage_access_v1(task,a)=2 and task.applicant_id<>a and not exists(
   select from tw_identity.data_submissions u where u.replaces_id=task.id and u.status='submitted');$new$);
select pg_temp.tw_update_patch('group_dashboard_v1',$old$count(*) filter(where w.state is null or w.state='received'),
    'review',count(*) filter(where w.state='in_review')$old$,
$new$count(*) filter(where (w.state is null or w.state='received') and not tw_identity.awaiting_update_v1(d)),
    'review',count(*) filter(where w.state='in_review' and not tw_identity.awaiting_update_v1(d))$new$);
drop function pg_temp.tw_update_patch(text,text,text);
