-- Private D3 conversation and historical read candidates. No operational grants.
begin;
alter table tw_identity.data_intake_gate add column workflow_history_enabled boolean not null default false,
 add column workflow_chat_enabled boolean not null default false;
-- D3 has never been activated; existing disposable fixtures roll back. Do
-- not invent chronological/step attribution for pre-existing chat records.
do $$begin
 if exists(select 1 from tw_identity.workflow_chat_entries) then raise exception 'Conversation migration requires explicit historical backfill';end if;
end $$;
alter table tw_identity.workflow_step_instances add unique(visit_id,id);
alter table tw_identity.workflow_chat_entries add column entry_sequence bigint not null check(entry_sequence between 1 and 9007199254740991),
 add column step_instance_id uuid not null,
 add column author_kind text,
 add column message_key uuid,
 add unique(visit_id,entry_sequence),
 add unique(visit_id,sender_id,message_key),
 add foreign key(visit_id,step_instance_id) references tw_identity.workflow_step_instances(visit_id,id),
 add constraint workflow_chat_author_shape check(
 (kind='message' and author_kind is not null and author_kind in ('applicant','staff') and message_key is not null and sender_id is not null)
 or (kind<>'message' and author_kind is null and message_key is null and sender_id is null)),
 add constraint workflow_chat_status_shape check(
 (kind in ('message','submission_requested','submission_received','submission_accepted') and official_status is null)
 or (kind='status_changed' and official_status is not null and official_status in ('awaiting_submission','in_review','approved','rejected'))
 or (kind='step_changed' and official_status is not null and official_status='completed')
 or (kind='group_changed' and official_status is not null and official_status='transferred'));
create index workflow_journey_applicant_page on tw_identity.workflow_applications(org_id,applicant_id,id);
create index workflow_staff_visit_page on tw_identity.workflow_visits(org_id,group_id,id);
create index workflow_units_step_page on tw_identity.workflow_submission_units(visit_id,step_instance_id,id);
-- Visit lock serializes sequence allocation and official event insertion.
-- Step attribution uses the exact unit for submission events, otherwise the
-- latest created step. A transition writes the source event BEFORE opening
-- the next step, so the official event stays linked to its source step.
create function tw_identity.workflow_chat_assign_context() returns trigger
language plpgsql security definer set search_path='' as $$
declare expected_step uuid;last_seq bigint;
begin
 perform tw_identity.workflow_require_visit_mutable(new.visit_id);
 if new.submission_unit_id is not null then
  select step_instance_id into strict expected_step from tw_identity.workflow_submission_units where visit_id=new.visit_id and id=new.submission_unit_id;
 else
  select id into strict expected_step from tw_identity.workflow_step_instances where visit_id=new.visit_id order by sequence desc limit 1;
 end if;
 if new.step_instance_id is not null and new.step_instance_id is distinct from expected_step then raise exception 'Chat step mismatch' using errcode='42501';end if;
 new.step_instance_id:=expected_step;
 select coalesce(max(entry_sequence),0) into last_seq from tw_identity.workflow_chat_entries where visit_id=new.visit_id;
 if last_seq>=9007199254740991 then raise exception 'Conversation sequence exhausted' using errcode='40001';end if;
 new.entry_sequence:=last_seq+1;
 new.created_at:=clock_timestamp();
 return new;
end $$;
create trigger workflow_chat_assign_context before insert on tw_identity.workflow_chat_entries for each row execute function tw_identity.workflow_chat_assign_context();
create function tw_identity.workflow_require_history() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.workflow_require_lifecycle();
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_history_enabled for share;
 if not found then raise exception 'Workflow history unavailable' using errcode='42501';end if;
end $$;
create function tw_identity.workflow_require_chat() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.workflow_require_history();
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_chat_enabled for share;
 if not found then raise exception 'Conversation unavailable' using errcode='42501';end if;
end $$;
-- Historical access retains current group eligibility/role; closed visits
-- are readable, never automatically writable. Initially paused/archived
-- groups are unavailable. No implicit organization-owner/Viewer access.
create function tw_identity.workflow_history_context(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_access text) returns tw_identity.workflow_visits
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();j tw_identity.workflow_applications%rowtype;v tw_identity.workflow_visits%rowtype;role_name text;
begin
 perform tw_identity.workflow_require_history();
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into j from tw_identity.workflow_applications where org_id=p_org and id=p_application for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 if p_access='applicant' then
  if j.applicant_id is distinct from a or tw_identity.native_applicant_eligible(p_org,p_group) is distinct from true then raise exception 'Access denied' using errcode='42501';end if;
 elsif p_access='staff' then
  role_name:=tw_identity.data_staff_role(p_org,p_group,a);
  if j.applicant_id=a or role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 else raise exception 'Invalid access' using errcode='22023';end if;
 select * into v from tw_identity.workflow_visits where org_id=p_org and group_id=p_group and application_id=j.id and id=p_visit for update;
 if not found then raise exception 'Visit unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_visit_mutable(v.id);
 return v;
end $$;
create function tw_identity.workflow_page_limit(p_limit integer) returns integer
language plpgsql immutable set search_path='' as $$
begin
 if p_limit is null or p_limit<1 or p_limit>50 then raise exception 'Invalid page size' using errcode='22023';end if;
 return p_limit;
end $$;
-- Private projection helper; callers authorize exact visit first.
create function tw_identity.workflow_visit_summary(v tw_identity.workflow_visits) returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object('applicationId',v.application_id,'visitId',v.id,'groupId',v.group_id,'groupName',g.name,
 'version',v.version,'visitNumber',v.visit_number,'visitRevision',v.revision,'visitState',v.state,'createdAt',v.created_at,
 'current',case when v.state='active' then (select jsonb_build_object('stepInstanceId',s.id,'stepId',s.step_id,'stepTitle',d.title,'stepRevision',s.revision,'stepState',s.state,'primarySubmissionId',u.id,'primarySubmissionRevision',u.revision,'primarySubmissionState',u.state)
 from tw_identity.workflow_step_instances s join tw_identity.workflow_steps d on (d.org_id,d.group_id,d.version,d.id)=(s.org_id,s.group_id,s.version,s.step_id)
 join tw_identity.workflow_submission_units u on u.visit_id=s.visit_id and u.step_instance_id=s.id and u.kind='primary'
 where s.visit_id=v.id and s.state in ('awaiting_submission','in_review')) else null end)
 from tw_identity.groups g where g.org_id=v.org_id and g.id=v.group_id
$$;
-- Applicant journey discovery: stable UUID keyset, no data from frozen or
-- currently inaccessible visits. Current visit is NULL if none is visible.
create function tw_identity.workflow_my_journeys(p_org uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();lim integer:=tw_identity.workflow_page_limit(p_limit);j record;items jsonb:='[]';n integer:=0;last_id uuid;more boolean:=false;cur jsonb;
begin
 perform tw_identity.workflow_require_history();
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'History unavailable' using errcode='42501';end if;
 for j in select w.id,w.created_at from tw_identity.workflow_applications w where w.org_id=p_org and w.applicant_id=a and (p_after is null or w.id>p_after)
 and exists(select 1 from tw_identity.workflow_visits v where v.application_id=w.id and v.org_id=p_org and tw_identity.workflow_destination_eligible(p_org,v.group_id,a)
 and not exists(select 1 from tw_identity.workflow_owner_deletions d where d.visit_id=v.id)) order by w.id limit lim+1 loop
  if n=lim then more:=true;exit;end if;
  select tw_identity.workflow_visit_summary(v) into cur from tw_identity.workflow_visits v where v.application_id=j.id and v.org_id=p_org and v.state='active'
   and tw_identity.workflow_destination_eligible(p_org,v.group_id,a) and not exists(select 1 from tw_identity.workflow_owner_deletions d where d.visit_id=v.id);
  items:=items||jsonb_build_array(jsonb_build_object('applicationId',j.id,'createdAt',j.created_at,'current',cur));n:=n+1;last_id:=j.id;
 end loop;
 return jsonb_build_object('items',items,'nextAfter',case when more then last_id else null end);
end $$;
create function tw_identity.workflow_my_visits(p_org uuid,p_application uuid,p_after integer,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();lim integer:=tw_identity.workflow_page_limit(p_limit);v tw_identity.workflow_visits%rowtype;items jsonb:='[]';n integer:=0;last_seq integer;more boolean:=false;
begin
 perform tw_identity.workflow_require_history();
 if p_after is not null and p_after<1 then raise exception 'Invalid cursor' using errcode='22023';end if;
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'History unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.workflow_applications where org_id=p_org and id=p_application and applicant_id=a for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 for v in select q.* from tw_identity.workflow_visits q where q.org_id=p_org and q.application_id=p_application and (p_after is null or q.visit_number>p_after)
 and tw_identity.workflow_destination_eligible(p_org,q.group_id,a) and not exists(select 1 from tw_identity.workflow_owner_deletions d where d.visit_id=q.id)
 order by q.visit_number limit lim+1 loop
  if n=lim then more:=true;exit;end if;
  items:=items||jsonb_build_array(tw_identity.workflow_visit_summary(v));n:=n+1;last_seq:=v.visit_number;
 end loop;
 return jsonb_build_object('applicationId',p_application,'items',items,'nextAfter',case when more then last_seq else null end);
end $$;
-- Staff only sees visits in their exact authorized group, never destination
-- summaries. Applicant identifiers are not necessary in this projection.
create function tw_identity.workflow_group_visits(p_org uuid,p_group uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();role_name text;lim integer:=tw_identity.workflow_page_limit(p_limit);v tw_identity.workflow_visits%rowtype;items jsonb:='[]';n integer:=0;last_id uuid;more boolean:=false;
begin
 perform tw_identity.workflow_require_history();
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'History unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found then raise exception 'History unavailable' using errcode='42501';end if;
 role_name:=tw_identity.data_staff_role(p_org,p_group,a);
 if role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 for v in select q.* from tw_identity.workflow_visits q join tw_identity.workflow_applications j on j.org_id=q.org_id and j.id=q.application_id
 where q.org_id=p_org and q.group_id=p_group and j.applicant_id<>a and (p_after is null or q.id>p_after)
 and not exists(select 1 from tw_identity.workflow_owner_deletions d where d.visit_id=q.id) order by q.id limit lim+1 loop
  if n=lim then more:=true;exit;end if;
  items:=items||jsonb_build_array(tw_identity.workflow_visit_summary(v));n:=n+1;last_id:=v.id;
 end loop;
 return jsonb_build_object('groupId',p_group,'items',items,'nextAfter',case when more then last_id else null end);
end $$;
create function tw_identity.workflow_visit_steps(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_access text,p_after integer,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s record;lim integer:=tw_identity.workflow_page_limit(p_limit);items jsonb:='[]';n integer:=0;last_seq integer;more boolean:=false;
begin
 v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 if p_after is not null and p_after<1 then raise exception 'Invalid cursor' using errcode='22023';end if;
 for s in select q.*,d.title from tw_identity.workflow_step_instances q join tw_identity.workflow_steps d on (d.org_id,d.group_id,d.version,d.id)=(q.org_id,q.group_id,q.version,q.step_id)
 where q.visit_id=v.id and (p_after is null or q.sequence>p_after) order by q.sequence limit lim+1 loop
  if n=lim then more:=true;exit;end if;
  items:=items||jsonb_build_array(jsonb_build_object('stepInstanceId',s.id,'stepId',s.step_id,'title',s.title,'sequence',s.sequence,'revision',s.revision,'state',s.state));
  n:=n+1;last_seq:=s.sequence;
 end loop;
 return jsonb_build_object('visit',tw_identity.workflow_visit_summary(v),'items',items,'nextAfter',case when more then last_seq else null end);
end $$;
create function tw_identity.workflow_step_units(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_access text,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u record;lim integer:=tw_identity.workflow_page_limit(p_limit);items jsonb:='[]';n integer:=0;last_id uuid;more boolean:=false;
begin
 v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step;
 if not found then raise exception 'Step unavailable' using errcode='42501';end if;
 for u in select q.*,f.definition->>'title' as title,exists(select 1 from tw_identity.workflow_optional_closures x where x.visit_id=q.visit_id and x.submission_id=q.id) as optional_closed
 from tw_identity.workflow_submission_units q join tw_identity.workflow_forms f on (f.org_id,f.group_id,f.version,f.step_id,f.id)=(q.org_id,q.group_id,q.version,q.step_id,q.form_id)
 where q.visit_id=v.id and q.step_instance_id=s.id and (p_after is null or q.id>p_after) order by q.id limit lim+1 loop
  if n=lim then more:=true;exit;end if;
  items:=items||jsonb_build_array(jsonb_build_object('submissionId',u.id,'title',u.title,'kind',u.kind,'required',u.required,'revision',u.revision,'state',u.state,'optionalClosed',u.optional_closed,'requestInstructions',u.request_instructions,'submittedAt',u.submitted_at));
  n:=n+1;last_id:=u.id;
 end loop;
 return jsonb_build_object('visitId',v.id,'stepInstanceId',s.id,'visitRevision',v.revision,'stepRevision',s.revision,'items',items,'nextAfter',case when more then last_id else null end);
end $$;
create function tw_identity.workflow_history_unit_detail(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,p_access text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;f tw_identity.workflow_forms%rowtype;
begin
 v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step;
 if not found then raise exception 'Step unavailable' using errcode='42501';end if;
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=p_unit;
 if not found then raise exception 'Submission unavailable' using errcode='42501';end if;
 select * into strict f from tw_identity.workflow_forms where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id and id=u.form_id and purpose=u.kind;
 return jsonb_build_object('progress',tw_identity.workflow_unit_receipt(v,s,u),'form',f.definition,
 'answers',case when p_access='applicant' or u.state in ('submitted','accepted') then u.answers else null end,
 'requestInstructions',u.request_instructions,'readyToProceed',v.state='active' and tw_identity.workflow_step_ready(v.id,s.id));
end $$;
-- No personal identity, email or raw principal ID leaves this projection.
-- Official events carry typed status/unit references, not user-authored text.
create function tw_identity.workflow_chat_projection(e tw_identity.workflow_chat_entries,p_actor uuid) returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object('entryId',e.id,'sequence',e.entry_sequence,'stepInstanceId',e.step_instance_id,'kind',e.kind,
 'author',coalesce(e.author_kind,'system'),'mine',coalesce(e.sender_id=p_actor,false),'body',e.body,
 'submissionId',e.submission_unit_id,'officialStatus',e.official_status,'createdAt',e.created_at)
$$;
create function tw_identity.workflow_chat_page(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_access text,p_before bigint,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();v tw_identity.workflow_visits%rowtype;e tw_identity.workflow_chat_entries%rowtype;lim integer:=tw_identity.workflow_page_limit(p_limit);items jsonb:='[]';n integer:=0;last_seq bigint;more boolean:=false;open_step uuid;
begin
 perform tw_identity.workflow_require_chat();
 v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 if p_before is not null and (p_before<1 or p_before>9007199254740991) then raise exception 'Invalid cursor' using errcode='22023';end if;
 for e in select q.* from tw_identity.workflow_chat_entries q where q.visit_id=v.id and (p_before is null or q.entry_sequence<p_before) order by q.entry_sequence desc limit lim+1 loop
  if n=lim then more:=true;exit;end if;
  items:=items||jsonb_build_array(tw_identity.workflow_chat_projection(e,a));n:=n+1;last_seq:=e.entry_sequence;
 end loop;
 if v.state='active' then select id into open_step from tw_identity.workflow_step_instances where visit_id=v.id and state in ('awaiting_submission','in_review');end if;
 return jsonb_build_object('visitId',v.id,'applicationId',v.application_id,'visitRevision',v.revision,'visitState',v.state,'currentStepInstanceId',open_step,
 'canSend',open_step is not null,'items',items,'nextBefore',case when more then last_seq else null end);
end $$;
create function tw_identity.workflow_chat_send(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_access text,p_key uuid,p_body text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();v tw_identity.workflow_visits%rowtype;e tw_identity.workflow_chat_entries%rowtype;
begin
 perform tw_identity.workflow_require_chat();
 if p_key is null or p_step is null or p_body is null or length(p_body)>2000 or p_body !~ '[^[:space:]]' then raise exception 'Invalid message' using errcode='22023';end if;
 v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 select * into e from tw_identity.workflow_chat_entries where visit_id=v.id and sender_id=a and message_key=p_key;
 if found then
  if e.step_instance_id is distinct from p_step or e.body is distinct from p_body or e.author_kind is distinct from p_access then raise exception 'Message key conflict' using errcode='40001';end if;
  return tw_identity.workflow_chat_projection(e,a);
 end if;
 if v.state<>'active' or not exists(select 1 from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step and state in ('awaiting_submission','in_review')) then raise exception 'Conversation closed or step changed' using errcode='42501';end if;
 insert into tw_identity.workflow_chat_entries(org_id,visit_id,sender_id,kind,body,step_instance_id,author_kind,message_key)
 values(v.org_id,v.id,a,'message',p_body,p_step,p_access,p_key) returning * into e;
 return tw_identity.workflow_chat_projection(e,a);
end $$;
revoke all on function tw_identity.workflow_chat_assign_context(),tw_identity.workflow_require_history(),tw_identity.workflow_require_chat(),tw_identity.workflow_history_context(uuid,uuid,uuid,uuid,text),tw_identity.workflow_page_limit(integer),tw_identity.workflow_visit_summary(tw_identity.workflow_visits),tw_identity.workflow_my_journeys(uuid,uuid,integer),tw_identity.workflow_my_visits(uuid,uuid,integer,integer),tw_identity.workflow_group_visits(uuid,uuid,uuid,integer),tw_identity.workflow_visit_steps(uuid,uuid,uuid,uuid,text,integer,integer),tw_identity.workflow_step_units(uuid,uuid,uuid,uuid,uuid,text,uuid,integer),tw_identity.workflow_history_unit_detail(uuid,uuid,uuid,uuid,uuid,uuid,text),tw_identity.workflow_chat_projection(tw_identity.workflow_chat_entries,uuid),tw_identity.workflow_chat_page(uuid,uuid,uuid,uuid,text,bigint,integer),tw_identity.workflow_chat_send(uuid,uuid,uuid,uuid,uuid,text,uuid,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
