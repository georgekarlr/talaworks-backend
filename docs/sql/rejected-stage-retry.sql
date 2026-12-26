-- Apply after stage-follow-ups, in one transaction. Only a rejected receipt
-- grants a new attempt. A later-stage retry keeps the original entry point.
set local lock_timeout='4s';
alter table tw_identity.data_submissions add column retry_of uuid references tw_identity.data_submissions(id),
 add constraint retry_origin_v1 check(retry_of is null or (retry_of<>id and replaces_id is null));
create unique index one_retry_v1 on tw_identity.data_submissions(retry_of)
 where retry_of is not null and status in ('draft','submitted');

create function tw_identity.retry_info_v1(s tw_identity.data_submissions,who uuid)
 returns jsonb language plpgsql stable set search_path='' as $$
declare previous tw_identity.data_submissions%rowtype; child tw_identity.data_submissions%rowtype;
 result jsonb:='{}'; latest int; issue text; mine boolean:=s.applicant_id=who;
begin
 if s.retry_of is not null then
  select * into previous from tw_identity.data_submissions x where x.id=s.retry_of and x.org_id=s.org_id
   and x.group_id=s.group_id and x.applicant_id=s.applicant_id and x.status='submitted';
  if found and (mine or tw_identity.stage_access_v1(previous,who)>0) then
   result:=jsonb_build_object('previousId',previous.id);
  end if;
 end if;
 if s.status<>'submitted' or not exists(select from tw_identity.data_case_workflow w
  where w.submission_id=s.id and w.decision='rejected' and w.state in ('rejected','closed')) then return result;end if;
 result:=result||jsonb_build_object('rejected',true);
 select * into child from tw_identity.data_submissions x where x.retry_of=s.id and x.org_id=s.org_id
  and x.group_id=s.group_id and x.applicant_id=s.applicant_id and x.status in ('draft','submitted');
 if found then
  if mine or (child.status='submitted' and tw_identity.stage_access_v1(child,who)>0) then
   result:=result||jsonb_build_object('childId',child.id,'childStatus',child.status);
  end if;
  return result;
 end if;
 if not mine then return result;end if;
 select max(version) into latest from tw_identity.intake_rule_versions where org_id=s.org_id and group_id=s.group_id;
 if latest is null or not coalesce(tw_identity.native_applicant_eligible(s.org_id,s.group_id),false) then issue:='intake';
 elsif exists(select from tw_identity.data_submissions x where x.org_id=s.org_id and x.group_id=s.group_id
  and x.applicant_id=who and x.status='draft') then issue:='draft';end if;
 return result||jsonb_strip_nulls(jsonb_build_object('version',latest,'issue',issue,
  'later',s.interactive_state ? 'entry',
  'stage',coalesce(s.interactive_state ? 'entry' and tw_identity.live_version_v1(s.org_id,s.group_id,s.rule_version)
   and exists(select from tw_identity.stage_visits_v1 v where v.org_id=s.org_id and v.child_id=s.id
     and v.entry_id::text=s.interactive_state->>'entry'),false)));
end $$;
revoke all on function tw_identity.retry_info_v1(tw_identity.data_submissions,uuid) from public,anon,authenticated,service_role;

create function pg_temp.tw_patch(n text,old_text text,new_text text) returns void language plpgsql as $$
declare src text;
begin
 select pg_get_functiondef(oid) into strict src from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(src,old_text))<>2 then raise exception 'Review predecessor %',n;end if;
 execute replace(src,old_text,new_text);
end $$;
-- Reuse the same locked staff transition for both events. A failure of
-- either step rolls back the decision, output cleanup and audit together.

select pg_temp.tw_patch('data_staff_command',$old$return tw_identity.data_staff_detail(p_org,p_group,p_id);$old$,$new$if p_command='reject' then
  return tw_identity.data_staff_command(p_org,p_group,p_id,r.revision+1,'close','Closed automatically after rejection.');
 end if;
 return tw_identity.data_staff_detail(p_org,p_group,p_id);$new$);

select pg_temp.tw_patch('data_draft_command',$old$if r.replaces_id is null and not exists$old$,$new$if r.replaces_id is null and r.retry_of is null and not exists$new$);

select pg_temp.tw_patch('file_draft_command',$old$if r.replaces_id is null and not exists$old$,$new$if r.replaces_id is null and r.retry_of is null and not exists$new$);

select pg_temp.tw_patch('flow_command_v1',$old$if r.replaces_id is null and not exists$old$,$new$if r.replaces_id is null and r.retry_of is null and not exists$new$);

select pg_temp.tw_patch('flow_command_v1',$old$'extraAnswers','contribution']$old$,$new$'extraAnswers','contribution','retries']$new$);

select pg_temp.tw_patch('flow_command_v1',$old$'progress',(progress-'history')||case$old$,$new$'progress',(progress-'history')||case when p_input->'retries'='true'::jsonb then
    jsonb_build_object('retry',tw_identity.retry_info_v1(r,a)) else '{}'::jsonb end||case$new$);

select pg_temp.tw_patch('case_activity_v1',$old$newest uuid; active boolean;$old$,$new$retry_mode text:=p_input->>'retry'; options jsonb;
 newest uuid; active boolean;$new$);

select pg_temp.tw_patch('case_activity_v1',$old$'updateForm','targetVersion']<>'{}'$old$,$new$'updateForm','targetVersion','retry','retryVersion']<>'{}'$new$);

select pg_temp.tw_patch('case_activity_v1',$old$if p_input ?| array['updateForm','targetVersion'] then$old$,$new$if p_input ?| array['retry','retryVersion'] then
  if cmd<>'continue' or not mine or r.status<>'submitted' or w.decision is distinct from 'rejected'
    or w.state not in ('rejected','closed') or coalesce(retry_mode,'') not in ('stage','restart')
    or p_input ?| array['before','body','updateForm','targetVersion']
    or rid is null or p_input->'confirm' is distinct from 'true'::jsonb
    or r.revision is distinct from (p_input->>'expectedRevision')::int
   then raise exception 'Reapplication unavailable' using errcode='42501';end if;
  options:=tw_identity.retry_info_v1(r,a);
  if options ? 'childId' then
   select * into strict child from tw_identity.data_submissions where id=(options->>'childId')::uuid and retry_of=r.id
     and applicant_id=a and org_id=o and group_id=g;
   if coalesce(child.interactive_state ? 'entry',false) <> (retry_mode='stage') then
    raise exception 'Another attempt exists' using errcode='40001';end if;
   child_key:=child.id;next_status:=child.status;
  else
   if options ? 'issue' or options->'rejected' is distinct from 'true'::jsonb
    or (retry_mode='stage' and options->'stage' is distinct from 'true'::jsonb)
    or (r.interactive_state is not null and p_input->'retryVersion' is distinct from
     case when retry_mode='stage' then to_jsonb(r.rule_version) else options->'version' end)
   then raise exception 'Refresh this receipt' using errcode='40001';end if;
   child_key:=null;
   next_form:=case when retry_mode='stage' then r.interactive_state->>'entry' end;
  end if;
 elsif p_input ?| array['updateForm','targetVersion'] then$new$);

select pg_temp.tw_patch('case_activity_v1',$old$if not mine or not ok or next_form is null or p_input->'confirm' is distinct from 'true'::jsonb
    or policy->>'checkpoint' is distinct from 'true' then$old$,$new$if retry_mode is null and (not mine or not ok or next_form is null or p_input->'confirm' is distinct from 'true'::jsonb
    or policy->>'checkpoint' is distinct from 'true') then$new$);

select pg_temp.tw_patch('case_activity_v1',$old$if exists(select 1 from tw_identity.attachment_rule_versions where org_id=o and group_id=g and rule_version=r.rule_version) then$old$,$new$if retry_mode='restart' then
    if exists(select from tw_identity.attachment_rule_versions where org_id=o and group_id=g and rule_version=(options->>'version')::int)
     then rules:=tw_identity.file_rule_for_applicant(o,g);
     else rules:=tw_identity.data_rule_for_applicant(o,g);end if;
    if rules.version is distinct from (options->>'version')::int then raise exception 'Form changed' using errcode='40001';end if;
   elsif exists(select 1 from tw_identity.attachment_rule_versions where org_id=o and group_id=g and rule_version=r.rule_version) then$new$);

select pg_temp.tw_patch('case_activity_v1',$old$if rules.version is distinct from r.rule_version or not tw_identity.native_applicant_eligible(o,g) then$old$,$new$if (retry_mode is distinct from 'restart' and rules.version is distinct from r.rule_version)
     or not tw_identity.native_applicant_eligible(o,g) then$new$);

select pg_temp.tw_patch('case_activity_v1',$old$insert into tw_identity.stage_visits_v1(org_id,source_id,child_id,entry_id) values(o,sid,child_key,next_form::uuid)
    on conflict(source_id) do update set child_id=excluded.child_id;
   insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key) values(child_key,o,g,a,r.rule_version,rid);
   insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,o,'stage_continued',sid);$old$,$new$if retry_mode is distinct from 'restart' then
    -- Reuse only a discarded draft's edge. Never disconnect a submitted stage.
    insert into tw_identity.stage_visits_v1 as edge(org_id,source_id,child_id,entry_id) values(o,sid,child_key,next_form::uuid)
     on conflict(source_id) do update set child_id=excluded.child_id,entry_id=excluded.entry_id
      where exists(select from tw_identity.data_submissions old where old.id=edge.child_id and old.status='discarded');
    if not found then raise exception 'Stage already started' using errcode='40001';end if;
   end if;
   insert into tw_identity.data_submissions(id,org_id,group_id,applicant_id,rule_version,creation_key,retry_of)
    values(child_key,o,g,a,rules.version,rid,case when retry_mode is not null then sid end);
   insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,o,
    case retry_mode when 'stage' then 'rejected_stage_retried' when 'restart' then 'application_restarted' else 'stage_continued' end,sid);$new$);
-- Retries do not advance the numbered stage. The rejected attempt remains
-- accessible on its own receipt with direct links in both directions.

select pg_temp.tw_patch('case_activity_v1',$old$from tw_identity.stage_visits_v1 where source_id=f.id$old$,$new$from tw_identity.stage_visits_v1 where source_id=f.id
    and (f.id<>sid or w.decision is distinct from 'rejected')$new$);

select pg_temp.tw_patch('case_activity_v1',$old$from family f join tw_identity.data_submissions s on s.id=f.id;$old$,$new$from family f join tw_identity.data_submissions s on s.id=f.id
 where s.id=sid or ((s.retry_of is null or s.status<>'draft')
  and not exists(select from tw_identity.data_submissions n where n.retry_of=s.id
   and (n.status='submitted' or (n.id=sid and n.status='draft')) and n.interactive_state ? 'entry'));$new$);

select pg_temp.tw_patch('case_activity_v1',$old$and w.state is distinct from 'closed'$old$,$new$and w.decision is distinct from 'rejected' and w.state is distinct from 'closed'$new$);

select pg_temp.tw_patch('case_activity_v1',$old$'state',coalesce(c.state,s.status)$old$,$new$'state',case when c.decision='rejected' then 'rejected' else coalesce(c.state,s.status) end$new$);

select pg_temp.tw_patch('case_activity_v1',$old$return jsonb_build_object('organizationId',o,'groupId',g,'submissionId',sid$old$,$new$if w.decision='rejected' and mine and retry_mode is null then
  options:=tw_identity.retry_info_v1(r,a);
  child_key:=(options->>'childId')::uuid;next_status:=options->>'childStatus';
 end if;
 return jsonb_build_object('organizationId',o,'groupId',g,'submissionId',sid$new$);

select pg_temp.tw_patch('review_steps_v1',$old$from tw_identity.stage_visits_v1 where source_id=b.id$old$,$new$from tw_identity.stage_visits_v1 where source_id=b.id
    and (b.id<>r.id or not exists(select from tw_identity.data_case_workflow where submission_id=r.id and decision='rejected'))$new$);

select pg_temp.tw_patch('review_steps_v1',$old$join tw_identity.data_submissions s on s.id=b.id
 )$old$,$new$join tw_identity.data_submissions s on s.id=b.id
  where s.id=r.id or not exists(select from tw_identity.data_submissions n where n.retry_of=s.id
    and n.status='submitted' and n.interactive_state ? 'entry')
 )$new$);

select pg_temp.tw_patch('review_steps_v1',$old$'state',case when s.interactive_state ? 'request'$old$,$new$'state',case when c.decision='rejected' then 'rejected' when s.interactive_state ? 'request'$new$);

drop function pg_temp.tw_patch(text,text,text);
