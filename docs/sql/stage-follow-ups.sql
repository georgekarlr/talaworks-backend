-- Apply atomically after form-resubmission. Follow-ups belong to one stage receipt.
set local lock_timeout='4s';

-- Only offer uploads on a live, verified managed plan for this version.
-- The labels change, but the server chooses the format and size policy.
create function tw_identity.follow_template_v1(s tw_identity.data_submissions)
 returns jsonb language sql stable set search_path='' as $$
 select v.slots->0 from tw_identity.attachment_rule_versions v
 join tw_identity.group_attachment_plans p on p.org_id=v.org_id and p.group_id=v.group_id
  and p.mode=v.mode and p.destination_id=v.destination_id
 join tw_identity.attachment_destinations d on d.org_id=v.org_id and d.group_id=v.group_id
  and d.id=v.destination_id and d.mode=v.mode and d.enabled and d.verified_at is not null
 join tw_identity.groups g on g.org_id=v.org_id and g.id=v.group_id and g.status='active'
 where v.org_id=s.org_id and v.group_id=s.group_id and v.rule_version=s.rule_version
 and v.mode='talaworks_managed' and (p.slots=v.slots or (tw_identity.live_version_v1(v.org_id,v.group_id,v.rule_version)
  and exists(select 1 from tw_identity.attachment_rule_versions latest where latest.org_id=v.org_id and latest.group_id=v.group_id
   and latest.rule_version>v.rule_version and latest.mode=p.mode and latest.destination_id=p.destination_id
   and latest.slots=p.slots and latest.rule_version=(select max(version) from tw_identity.intake_rule_versions
    where org_id=v.org_id and group_id=v.group_id))))
 and tw_identity.configured_destination_accepts_new_files(v.destination_id)
$$;

create function tw_identity.follow_slots_v1(p jsonb) returns jsonb
 language sql immutable set search_path='' as $$
 select coalesce(p#>'{followUp,files}','[]')||coalesce((
  select jsonb_agg(f) from jsonb_array_elements(p->'responses') r
  cross join lateral jsonb_array_elements(r->'files') f),'[]')||coalesce((
  select jsonb_agg(c->'slot') from jsonb_array_elements(p->'contributions') c where c ? 'slot'),'[]')
$$;

-- Keep the uploader as the reservation principal. Staff may reserve only
-- their own server-issued slots. Recheck access at each transfer step.
-- Keep the uploader as the reservation principal. Staff may reserve only
-- their own server-issued slots. Recheck access at each transfer step.
-- Invalidate the earlier staff review without changing the author, files or
-- release. A fresh case AND output revision must be confirmed after a change.
create function tw_identity.output_upload_open_v1(sid uuid) returns boolean
 language sql stable set search_path='' as $$
 select exists(select from tw_identity.approval_output_drafts d join tw_identity.approval_output_reservations x on x.draft_id=d.id
  where d.submission_id=sid and x.released_at is null and (x.committed_at is null or x.cleanup_requested_at is not null))
$$;

create function tw_identity.follow_review_v1() returns trigger
 language plpgsql security definer set search_path='' as $$
begin
 if new.update_requested_version is null and exists(select from tw_identity.data_case_workflow w
   where w.submission_id=new.id and w.state='in_review' and w.decision is null)
  and not tw_identity.output_upload_open_v1(new.id) then
  update tw_identity.approval_output_drafts d set case_revision=new.revision,revision=d.revision+1
   where d.submission_id=new.id and d.case_revision<new.revision
    and not exists(select from tw_identity.approval_output_releases l where l.submission_id=new.id);
 end if;
 return new;
end $$;
revoke all on function tw_identity.output_upload_open_v1(uuid),tw_identity.follow_review_v1()
 from public,anon,authenticated,service_role;
create trigger follow_review after update of revision on tw_identity.data_submissions
 for each row when(old.status='submitted' and new.status='submitted' and new.interactive_state is not null
  and old.revision<new.revision and (new.interactive_state ? 'request' or old.interactive_state ? 'request'
   or new.interactive_state ? 'contributions'))
 execute function tw_identity.follow_review_v1();

create function tw_identity.may_contribute_v1(s tw_identity.data_submissions,who uuid)
 returns boolean language sql stable set search_path='' as $$
 select coalesce(who is not null and not tw_identity.output_upload_open_v1(s.id) and s.status='submitted' and s.interactive_state is not null
  and not tw_identity.awaiting_update_v1(s)
  and exists(select from tw_identity.groups g where g.org_id=s.org_id and g.id=s.group_id and g.status='active')
  and exists(select from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state='in_review' and w.decision is null)
  and (s.applicant_id=who or (tw_identity.stage_access_v1(s,who)=2
   and tw_identity.data_staff_role(s.org_id,s.group_id,who) in ('Owner','Manager','Processor','Approver'))),false)
$$;

create function tw_identity.own_contribution_v1(p jsonb,who uuid,slot uuid)
 returns boolean language sql immutable set search_path='' as $$
 select exists(select from jsonb_array_elements(p->'contributions') c
  where c->>'author'=who::text and c#>>'{slot,slotId}'=slot::text)
$$;

create function tw_identity.contribution_v1(s tw_identity.data_submissions,who uuid,input jsonb)
 returns jsonb language plpgsql set search_path='' as $$
declare item jsonb; template jsonb; title text:=btrim(input->>'label'); answer text:=btrim(input->>'answer');
begin
 if not tw_identity.may_contribute_v1(s,who) then raise exception 'Stage unavailable' using errcode='42501';end if;
 if jsonb_typeof(input) is distinct from 'object' or input-array['label','answer','file']<>'{}'::jsonb
  or jsonb_typeof(input->'label') is distinct from 'string' or length(title) not between 1 and 80 or title !~ '[^[:space:]]' or title ~ '[[:cntrl:]]'
  or (input ? 'file' and input->'file'<>'true'::jsonb) or (input ? 'answer' and (jsonb_typeof(input->'answer')<>'string'
   or length(answer) not between 1 and 500 or answer !~ '[^[:space:]]'))
  or not (input ?| array['file','answer']) then raise exception 'Invalid contribution' using errcode='22023';end if;
 item:=jsonb_build_object('label',title,'author',who,'staff',who<>s.applicant_id,'sentAt',now());
 if input ? 'answer' then item:=item||jsonb_build_object('answer',answer);end if;
 if input ? 'file' then
  template:=tw_identity.follow_template_v1(s);
  if template is null or (select count(*) from tw_identity.attachment_reservations x where x.submission_id=s.id and x.released_at is null)
    +jsonb_array_length(tw_identity.follow_slots_v1(s.interactive_state))>=100
   then raise exception 'Files unavailable' using errcode='42501';end if;
  item:=item||jsonb_build_object('slot',template||jsonb_build_object('label',title,'slotId',gen_random_uuid(),'minFiles',1,'maxFiles',1));
 end if;
 return item;
end $$;

revoke all on function tw_identity.may_contribute_v1(tw_identity.data_submissions,uuid),
 tw_identity.own_contribution_v1(jsonb,uuid,uuid),
 tw_identity.contribution_v1(tw_identity.data_submissions,uuid,jsonb)
 from public,anon,authenticated,service_role;

create function tw_identity.follow_pending_v1(s tw_identity.data_submissions, slot uuid) returns boolean
 language sql stable set search_path='' as $$
 select (tw_identity.own_contribution_v1(s.interactive_state,tw_identity.actor(),slot)
   and tw_identity.may_contribute_v1(s,tw_identity.actor())) or coalesce(s.status='submitted' and s.applicant_id=tw_identity.actor()
  and s.interactive_state ? 'request' and not tw_identity.awaiting_update_v1(s)
  and exists(select from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state='in_review' and w.decision is null)
  and exists(select from jsonb_array_elements(s.interactive_state#>'{followUp,files}') f where f->>'slotId'=slot::text),false)
$$;

create function tw_identity.follow_request_v1(s tw_identity.data_submissions,input jsonb)
 returns jsonb language plpgsql set search_path='' as $$
declare qs jsonb:=input->'questions'; fs jsonb:=input->'files'; template jsonb; slots jsonb:='[]'; item jsonb;
begin
 if jsonb_typeof(input) is distinct from 'object' or input-array['questions','files']<>'{}'::jsonb
  or jsonb_typeof(qs) is distinct from 'array' or jsonb_typeof(fs) is distinct from 'array'
  or jsonb_array_length(qs)>5 or jsonb_array_length(fs)>5 or qs||fs='[]'::jsonb then
  raise exception 'Invalid follow-up' using errcode='22023';end if;
 if exists(select from jsonb_array_elements(qs||fs) x where jsonb_typeof(x)<>'string'
  or length(x#>>'{}') not between 1 and 80 or x#>>'{}' !~ '[^[:space:]]' or x#>>'{}' ~ '[[:cntrl:]]')
  or (select count(distinct lower(btrim(x))) from jsonb_array_elements_text(qs||fs) x)<>jsonb_array_length(qs||fs)
  then raise exception 'Invalid or duplicate label' using errcode='22023';end if;
 if fs<>'[]'::jsonb then
  template:=tw_identity.follow_template_v1(s);
  if template is null or (select count(*) from tw_identity.attachment_reservations x where x.submission_id=s.id and x.released_at is null)+jsonb_array_length(fs)>100
   then raise exception 'Files unavailable' using errcode='42501';end if;
  for item in select value from jsonb_array_elements(fs) loop
   slots:=slots||jsonb_build_array(template||jsonb_build_object('label',item,'slotId',gen_random_uuid(),'minFiles',1,'maxFiles',1));
  end loop;
 end if;
 return jsonb_build_object('questions',qs,'files',slots);
end $$;

create function tw_identity.follow_answer_v1(s tw_identity.data_submissions,answers jsonb)
 returns jsonb language plpgsql set search_path='' as $$
declare req jsonb:=s.interactive_state->'followUp';
begin
 if req is null or jsonb_typeof(answers) is distinct from 'array' or jsonb_array_length(answers)<>jsonb_array_length(req->'questions')
  or exists(select from jsonb_array_elements(answers) x where jsonb_typeof(x)<>'string' or length(x#>>'{}') not between 1 and 500
   or x#>>'{}' !~ '[^[:space:]]') then raise exception 'Complete requested answers' using errcode='22023';end if;
 if exists(select from jsonb_array_elements(req->'files') f where not exists(
  select from tw_identity.attachment_reservations x
  join tw_identity.committed_attachments c on c.reservation_id=x.id
  join tw_identity.storage_attempts_v2 b on b.applicant_reservation_id=x.id and b.mode='talaworks_managed' and b.published_at is not null
  where x.submission_id=s.id and x.applicant_id=s.applicant_id and x.rule_version=s.rule_version and x.slot_id=(f->>'slotId')::uuid
   and x.released_at is null and x.cleanup_requested_at is null))
  then raise exception 'Complete requested uploads' using errcode='23514';end if;
 return req||jsonb_build_object('answers',answers,'sentAt',now());
end $$;

revoke all on function tw_identity.follow_template_v1(tw_identity.data_submissions),
 tw_identity.follow_slots_v1(jsonb),tw_identity.follow_pending_v1(tw_identity.data_submissions,uuid),
 tw_identity.follow_request_v1(tw_identity.data_submissions,jsonb),tw_identity.follow_answer_v1(tw_identity.data_submissions,jsonb)
 from public,anon,authenticated,service_role;

create function pg_temp.tw_patch(n text,old_text text,new_text text) returns void language plpgsql as $$
declare src text;
begin
 select pg_get_functiondef(oid) into strict src from pg_proc where pronamespace='tw_identity'::regnamespace and proname=n;
 if cardinality(string_to_array(src,old_text))<>2 then raise exception 'Review predecessor %',n;end if;
 execute replace(src,old_text,new_text);
end $$;

select pg_temp.tw_patch('flow_command_v1',$old$'staffWorkspace','formUpdates'$old$,$new$'staffWorkspace','formUpdates','followUps','followUp','extraAnswers','contribution'$new$);

select pg_temp.tw_patch('flow_command_v1',$old$perform tw_identity.require_data_intake();$old$,$new$if (cmd<>'request' and p_input ? 'followUp') or (cmd<>'correct' and p_input ? 'extraAnswers') then
  raise exception 'Unexpected follow-up' using errcode='22023';end if;
 perform tw_identity.require_data_intake();$new$);

select pg_temp.tw_patch('flow_command_v1',$old$can_request:=tw_identity.stage_access_v1$old$,$new$can_request:=not tw_identity.output_upload_open_v1(sid) and tw_identity.stage_access_v1$new$);

select pg_temp.tw_patch('flow_command_v1',$old$msg:=btrim(p_input->>'message');$old$,$new$if p_input ? 'followUp' then
   progress:=progress||jsonb_build_object('followUp',tw_identity.follow_request_v1(r,p_input->'followUp'));
  end if;
  msg:=btrim(p_input->>'message');$new$);

select pg_temp.tw_patch('flow_command_v1',$old$not (prev ? 'requestedFiles')$old$,$new$not (prev ?| array['requestedFiles','followUp'])$new$);

select pg_temp.tw_patch('flow_command_v1',$old$progress:=progress||jsonb_build_object('history',$old$,$new$if prev ? 'contributions' then progress:=progress||jsonb_build_object('contributions',prev->'contributions');end if;
  if prev ? 'responses' then progress:=progress||jsonb_build_object('responses',prev->'responses');end if;
  if prev ? 'followUp' or p_input ? 'extraAnswers' then
   progress:=progress||jsonb_build_object('responses',coalesce(prev->'responses','[]')||
     jsonb_build_array(tw_identity.follow_answer_v1(r,p_input->'extraAnswers')));
  end if;
  progress:=progress||jsonb_build_object('history',$new$);

select pg_temp.tw_patch('flow_command_v1',$old$if cmd='request' then perform tw_identity.group_directory_lock(o,a);$old$,$new$if cmd='request' and (not (p_input ? 'contribution') or not exists(
   select from tw_identity.data_submissions where id=sid and org_id=o and group_id=g and applicant_id=a))
   then perform tw_identity.group_directory_lock(o,a);$new$);

select pg_temp.tw_patch('flow_command_v1',$old$elsif cmd='request' then raise exception$old$,$new$elsif cmd='request' and not (p_input ? 'contribution') then raise exception$new$);

select pg_temp.tw_patch('flow_command_v1',$old$elsif cmd='request' then
  if not can_request$old$,$new$elsif cmd='request' and p_input ? 'contribution' then
  if p_input ?| array['message','requestedFiles','followUp'] then raise exception 'Separate requests' using errcode='22023';end if;
  progress:=progress||jsonb_build_object('contributions',coalesce(progress->'contributions','[]')||
   jsonb_build_array(tw_identity.contribution_v1(r,a,p_input->'contribution')));
 elsif cmd='request' then
  if not can_request$new$);

select pg_temp.tw_patch('flow_command_v1',$old$'interactive_'||cmd$old$,$new$case when cmd='request' and p_input ? 'contribution' then 'interactive_contribution' else 'interactive_'||cmd end$new$);

select pg_temp.tw_patch('flow_command_v1',$old$where x.submission_id=sid and x.applicant_id=r.applicant_id and x.released_at is null
   order by$old$,$new$where x.submission_id=sid and (x.applicant_id=r.applicant_id or tw_identity.own_contribution_v1(r.interactive_state,x.applicant_id,x.slot_id))
    and x.released_at is null
   order by$new$);

select pg_temp.tw_patch('submitted_attachment_list',$old$x.applicant_id=r.applicant_id$old$,$new$(x.applicant_id=r.applicant_id or tw_identity.own_contribution_v1(r.interactive_state,x.applicant_id,x.slot_id))$new$);

select pg_temp.tw_patch('submitted_attachment_page',$old$x.applicant_id=r.applicant_id$old$,$new$(x.applicant_id=r.applicant_id or tw_identity.own_contribution_v1(r.interactive_state,x.applicant_id,x.slot_id))$new$);

select pg_temp.tw_patch('service_attachment_read_target',$old$x.applicant_id=r.applicant_id$old$,$new$(x.applicant_id=r.applicant_id or tw_identity.own_contribution_v1(r.interactive_state,x.applicant_id,x.slot_id))$new$);

select pg_temp.tw_patch('reserve_attachment',$old$where id=p_submission and applicant_id=a;$old$,$new$s where id=p_submission and (applicant_id=a or (tw_identity.own_contribution_v1(s.interactive_state,a,p_slot)
  and tw_identity.may_contribute_v1(s,a)));$new$);

select pg_temp.tw_patch('reserve_attachment',$old$where id=p_submission and applicant_id=a and status$old$,$new$s where id=p_submission and (applicant_id=a or (tw_identity.own_contribution_v1(s.interactive_state,a,p_slot)
  and tw_identity.may_contribute_v1(s,a))) and status$new$);

select pg_temp.tw_patch('attachment_transfer_context',$old$where id=r.submission_id and applicant_id=a and org_id$old$,$new$s where id=r.submission_id and (applicant_id=a or (tw_identity.own_contribution_v1(s.interactive_state,a,r.slot_id)
  and tw_identity.may_contribute_v1(s,a))) and org_id$new$);

select pg_temp.tw_patch('flow_command_v1',$old$if p_input->'staffWorkspace'=$old$,$new$progress:=progress-'contributions';
 if p_input->'followUps' is distinct from 'true'::jsonb then
  progress:=progress-'followUp'-'responses';
 else
  if not (progress ? 'request') then progress:=progress-'followUp';end if;
  if tw_identity.may_contribute_v1(r,a) then
   progress:=progress||jsonb_build_object('canAdd',true);
   if tw_identity.follow_template_v1(r) is not null then
    progress:=progress||jsonb_build_object('fileTemplate',tw_identity.follow_template_v1(r));
   end if;
  end if;
  if r.interactive_state ? 'contributions' then
   progress:=progress||jsonb_build_object('contributions',(select jsonb_agg((c-'author')||
    jsonb_build_object('mine',c->>'author'=a::text) order by idx)
    from jsonb_array_elements(r.interactive_state->'contributions') with ordinality t(c,idx)));
  end if;
 end if;
 if p_input->'staffWorkspace'=$new$);

select pg_temp.tw_patch('flow_slot_v1',$old$jsonb_array_elements(progress->'slots')$old$,$new$jsonb_array_elements((progress->'slots')||tw_identity.follow_slots_v1(progress))$new$);

select pg_temp.tw_patch('flow_walk_v1',$old$and not (x.slot_id=any(slots))$old$,$new$and not (x.slot_id=any(slots))
  and not exists(select from tw_identity.data_submissions d cross join lateral jsonb_array_elements(tw_identity.follow_slots_v1(d.interactive_state)) supplemental
   where d.id=sid and d.status='submitted' and supplemental->>'slotId'=x.slot_id::text)$new$);

select pg_temp.tw_patch('submitted_attachment_list',$old$jsonb_array_elements(v.slots)$old$,$new$jsonb_array_elements(v.slots||tw_identity.follow_slots_v1(r.interactive_state))$new$);

select pg_temp.tw_patch('submitted_attachment_page',$old$jsonb_array_elements(v.slots)$old$,$new$jsonb_array_elements(v.slots||tw_identity.follow_slots_v1(r.interactive_state))$new$);

select pg_temp.tw_patch('reserve_attachment',$old$draft.status='submitted' and not replacing$old$,$new$draft.status='submitted' and not replacing and not tw_identity.follow_pending_v1(draft,p_slot)$new$);

select pg_temp.tw_patch('reserve_attachment',$old$jsonb_array_elements(v.slots) f$old$,$new$jsonb_array_elements(v.slots||tw_identity.follow_slots_v1(draft.interactive_state)) f$new$);

select pg_temp.tw_patch('reserve_attachment',$old$select count(*) into n from tw_identity.attachment_reservations$old$,$new$if not replacing and tw_identity.follow_pending_v1(draft,p_slot) then
  -- A retry can reclaim an unused reservation, never an attempted transfer.
  update tw_identity.attachment_reservations x set released_at=clock_timestamp(),release_reason='never_claimed'
   where x.submission_id=draft.id and x.applicant_id=a and x.slot_id=p_slot and x.released_at is null
    and tw_identity.unclaimed_file_reservation_v3('applicant',x.id,x.object_id);
 end if;
 select count(*) into n from tw_identity.attachment_reservations$new$);

select pg_temp.tw_patch('attachment_transfer_context',$old$not (tw_identity.edit_intent_v1(d,$old$,$new$not (tw_identity.follow_pending_v1(d,r.slot_id) or tw_identity.edit_intent_v1(d,$new$);

select pg_temp.tw_patch('decision_permitted_v1',$old$if p is null then return true;$old$,$new$if r.interactive_state ? 'request' then return false;end if;
 if p is null then return true;$new$);

select pg_temp.tw_patch('output_case_context',$old$if tw_identity.awaiting_update_v1(r)$old$,$new$if r.interactive_state ? 'request' or tw_identity.awaiting_update_v1(r)$new$);

select pg_temp.tw_patch('form_update_info_v1',$old$elsif not mine and tw_identity.stage_access_v1$old$,$new$elsif not mine and not (s.interactive_state ? 'request') and tw_identity.stage_access_v1$new$);

drop function pg_temp.tw_patch(text,text,text);
