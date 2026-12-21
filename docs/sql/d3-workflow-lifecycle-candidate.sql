-- D3 private lifecycle candidate. No operational grants or production activation.
begin;
-- Initial admission is an owner-private fixture-only configuration. The future
-- activation command must also exclude competing legacy intake and prove routing
-- and storage readiness. Existing D1/D2 groups are not implicitly migrated.
create table tw_identity.workflow_admissions(
 org_id uuid not null,group_id uuid not null,version integer not null,
 primary key(org_id,group_id),
 foreign key(org_id,group_id,version) references tw_identity.workflow_versions(org_id,group_id,version)
);
alter table tw_identity.workflow_admissions enable row level security;
revoke all on tw_identity.workflow_admissions from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
alter table tw_identity.workflow_submission_units
 add column request_instructions text not null default '' check(length(request_instructions)<=2000),
 add column request_visit_revision integer check(request_visit_revision>0),
 add constraint workflow_request_context check(kind='primary' and request_instructions='' and request_visit_revision is null or kind='additional');
-- A command may only mutate draft values, not a submitted snapshot.
create or replace function tw_identity.workflow_guard_child() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_op='UPDATE' then
  if new.visit_id is distinct from old.visit_id or new.id is distinct from old.id or new.org_id is distinct from old.org_id then raise exception 'Workflow scope immutable' using errcode='42501';end if;
  if tg_table_name='workflow_step_instances' and (to_jsonb(new)-array['revision','state']) is distinct from (to_jsonb(old)-array['revision','state']) then raise exception 'Step scope immutable' using errcode='42501';end if;
  if tg_table_name='workflow_submission_units' then
   if (to_jsonb(new)-array['revision','state','answers','submitted_at']) is distinct from (to_jsonb(old)-array['revision','state','answers','submitted_at']) then raise exception 'Submission scope immutable' using errcode='42501';end if;
   if old.state in ('submitted','accepted','cancelled') and (new.answers is distinct from old.answers or new.submitted_at is distinct from old.submitted_at or (new.state is distinct from old.state and not(old.state='submitted' and new.state='accepted'))) then raise exception 'Submitted snapshot immutable' using errcode='42501';end if;
  end if;
 end if;
 perform tw_identity.workflow_require_visit_mutable(new.visit_id);
 return new;
end $$;

create function tw_identity.workflow_require_lifecycle() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_instances_enabled for share;
 if not found then raise exception 'Workflow unavailable' using errcode='42501';end if;
end $$;
-- Independently validate SQL answers, rather than trusting browser/TS checks.
-- NULL means no authoritative attachment evidence is available. Only the
-- private storage-aware validator supplies a boolean after checking every field.
create function tw_identity.workflow_validate_answer_values(p_form jsonb,p_answers jsonb,p_complete boolean,p_has_files boolean) returns void
language plpgsql set search_path='' as $$
declare f jsonb;x jsonb;k text;kind text;item jsonb;seen text[];value_text text;d date;meaningful boolean:=false;
begin
 perform tw_identity.workflow_validate_form(p_form);
 if p_complete is null or jsonb_typeof(p_answers) is distinct from 'object' or octet_length(p_answers::text)>12000 then raise exception 'Invalid answers' using errcode='22023';end if;
 if exists(select 1 from jsonb_object_keys(p_answers) as answer(key) where not exists(select 1 from jsonb_array_elements(p_form->'fields') as field(f) where field.f->>'id'=answer.key and field.f->>'type'<>'attachment')) then raise exception 'Unknown answer field' using errcode='22023';end if;
 for f in select value from jsonb_array_elements(p_form->'fields') loop
  k:=f->>'id';kind:=f->>'type';x:=p_answers->k;
  if kind='attachment' then
   if p_complete and p_has_files is null then raise exception 'Verified attachment integration unavailable' using errcode='42501';end if;
   continue;
  end if;
  if x is null or x='null'::jsonb then
   if p_complete and (f->>'required')::boolean then raise exception 'Required answer missing' using errcode='22023';end if;
   continue;
  end if;
  if kind in ('short_text','long_text') then
   if not tw_identity.workflow_text(x,case when kind='short_text' then 200 else 2000 end,false) then raise exception 'Invalid text answer' using errcode='22023';end if;
   if (x#>>'{}') ~ '[^[:space:]]' then meaningful:=true;
   elsif p_complete and (f->>'required')::boolean then raise exception 'Required answer missing' using errcode='22023';end if;
  elsif kind='number' then
   if jsonb_typeof(x) is distinct from 'number' then raise exception 'Invalid number' using errcode='22023';end if;
   if abs((x#>>'{}')::numeric)>1000000000000 then raise exception 'Number outside supported range' using errcode='22023';end if;
   meaningful:=true;
  elsif kind='date' then
   if jsonb_typeof(x) is distinct from 'string' or (x#>>'{}') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid date' using errcode='22023';end if;
   begin
    d:=(x#>>'{}')::date;
    if to_char(d,'YYYY-MM-DD')<>(x#>>'{}') then raise exception 'Invalid date' using errcode='22023';end if;
   exception when invalid_datetime_format or datetime_field_overflow then raise exception 'Invalid date' using errcode='22023';end;
   meaningful:=true;
  elsif kind='select' then
   if not tw_identity.workflow_uuid(x) or not exists(select 1 from jsonb_array_elements(f->'options') as o(v) where o.v->>'id'=x#>>'{}') then raise exception 'Invalid choice' using errcode='22023';end if;
   meaningful:=true;
  elsif kind='checkboxes' then
   if jsonb_typeof(x) is distinct from 'array' then raise exception 'Invalid choices' using errcode='22023';end if;
   seen:='{}';
   for item in select value from jsonb_array_elements(x) loop
    value_text:=item#>>'{}';
    if not tw_identity.workflow_uuid(item) or value_text=any(seen) or not exists(select 1 from jsonb_array_elements(f->'options') as o(v) where o.v->>'id'=value_text) then raise exception 'Invalid choice' using errcode='22023';end if;
    seen:=array_append(seen,value_text);
   end loop;
   if cardinality(seen)>0 then meaningful:=true;
   elsif p_complete and (f->>'required')::boolean then raise exception 'Required answer missing' using errcode='22023';end if;
  else raise exception 'Unsupported answer' using errcode='22023';end if;
 end loop;
 if p_complete and not meaningful and p_has_files is not true then raise exception 'Meaningful submission required' using errcode='22023';end if;
end $$;
create function tw_identity.workflow_validate_answers(p_form jsonb,p_answers jsonb,p_complete boolean) returns void
language sql set search_path='' as $$
 select tw_identity.workflow_validate_answer_values(p_form,p_answers,p_complete,null::boolean)
$$;
revoke all on function tw_identity.workflow_validate_answer_values(jsonb,jsonb,boolean,boolean)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

create function tw_identity.workflow_unit_receipt(v tw_identity.workflow_visits,s tw_identity.workflow_step_instances,u tw_identity.workflow_submission_units) returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object('applicationId',v.application_id,'visitId',v.id,'visitRevision',v.revision,
 'stepInstanceId',s.id,'stepRevision',s.revision,'stepState',s.state,
 'submissionId',u.id,'submissionRevision',u.revision,'submissionState',u.state,'kind',u.kind,'required',u.required)
$$;
-- Shared order: gate -> organization -> group -> application -> visit ->
-- step -> submission. Owner deletion already uses org/group/visit; no
-- independent worker may take child locks before the visit lock.
create function tw_identity.workflow_visit_context(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_access text) returns tw_identity.workflow_visits
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();v tw_identity.workflow_visits%rowtype;j tw_identity.workflow_applications%rowtype;role_name text;
begin
 perform tw_identity.workflow_require_lifecycle();
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into j from tw_identity.workflow_applications where org_id=p_org and id=p_application for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 if p_access='applicant' then
  if j.applicant_id is distinct from a or not coalesce(tw_identity.native_applicant_eligible(p_org,p_group),false) then raise exception 'Access denied' using errcode='42501';end if;
 elsif p_access='staff' then
  role_name:=tw_identity.data_staff_role(p_org,p_group,a);
  if j.applicant_id=a or role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 else raise exception 'Invalid access' using errcode='22023';end if;
 select * into v from tw_identity.workflow_visits where id=p_visit and application_id=j.id and org_id=p_org and group_id=p_group for update;
 if not found or v.state<>'active' then raise exception 'Visit unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_visit_mutable(v.id);
 return v;
end $$;
create function tw_identity.workflow_open_step(v tw_identity.workflow_visits,p_step uuid,p_sequence integer) returns tw_identity.workflow_submission_units
language plpgsql security definer set search_path='' as $$
declare s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;f tw_identity.workflow_forms%rowtype;
begin
 perform tw_identity.workflow_require_visit_mutable(v.id);
 select * into strict f from tw_identity.workflow_forms where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=p_step and purpose='primary';
 insert into tw_identity.workflow_step_instances(org_id,group_id,version,visit_id,step_id,sequence) values(v.org_id,v.group_id,v.version,v.id,p_step,p_sequence) returning * into s;
 insert into tw_identity.workflow_submission_units(org_id,group_id,version,visit_id,step_id,step_instance_id,form_id,kind,required,request_key)
 values(v.org_id,v.group_id,v.version,v.id,p_step,s.id,f.id,'primary',true,gen_random_uuid()) returning * into u;
 insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'status_changed','awaiting_submission');
 return u;
end $$;
-- Keep admission, route previews and transfer checks on one repeat policy.
create function tw_identity.workflow_already_visited(p_org uuid,p_group uuid,p_applicant uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.workflow_visits v join tw_identity.workflow_applications j on j.id=v.application_id
  where v.org_id=p_org and v.group_id=p_group and j.applicant_id=p_applicant)
$$;
revoke all on function tw_identity.workflow_already_visited(uuid,uuid,uuid)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

create function tw_identity.workflow_start(p_org uuid,p_group uuid,p_version integer,p_key uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();j tw_identity.workflow_applications%rowtype;v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;first_step uuid;
begin
 perform tw_identity.workflow_require_lifecycle();
 if p_key is null or p_version is null or p_version<1 then raise exception 'Invalid application key' using errcode='22023';end if;
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found or not coalesce(tw_identity.native_applicant_eligible(p_org,p_group),false) then raise exception 'Access denied' using errcode='42501';end if;
 select * into j from tw_identity.workflow_applications where org_id=p_org and applicant_id=a and creation_key=p_key for update;
 if found then
  select * into v from tw_identity.workflow_visits where application_id=j.id and visit_number=1 for update;
  if not found then raise exception 'Application unavailable' using errcode='42501';end if;
  if v.group_id is distinct from p_group or v.version is distinct from p_version then raise exception 'Application key conflict' using errcode='40001';end if;
  perform tw_identity.workflow_require_visit_mutable(v.id);
  select * into strict s from tw_identity.workflow_step_instances where visit_id=v.id and sequence=1;
  select * into strict u from tw_identity.workflow_submission_units where step_instance_id=s.id and kind='primary';
  return tw_identity.workflow_unit_receipt(v,s,u);
 end if;
 if not exists(select 1 from tw_identity.workflow_admissions x join tw_identity.workflow_versions y using(org_id,group_id,version) where x.org_id=p_org and x.group_id=p_group and x.version=p_version and y.sealed_at is not null)
 or exists(select 1 from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group) then raise exception 'Workflow admission unavailable' using errcode='42501';end if;
 -- Initial no-repeat policy; no implicit legacy intake conversion.
 if tw_identity.workflow_already_visited(p_org,p_group,a) then raise exception 'Repeat application unavailable' using errcode='40001';end if;
 select id into strict first_step from tw_identity.workflow_steps where org_id=p_org and group_id=p_group and version=p_version and position=1;
 insert into tw_identity.workflow_applications(org_id,applicant_id,creation_key) values(p_org,a,p_key) returning * into j;
 insert into tw_identity.workflow_visits(org_id,application_id,group_id,version,visit_number) values(p_org,j.id,p_group,p_version,1) returning * into v;
 u:=tw_identity.workflow_open_step(v,first_step,1);
 select * into strict s from tw_identity.workflow_step_instances where id=u.step_instance_id;
 return tw_identity.workflow_unit_receipt(v,s,u);
end $$;

create function tw_identity.workflow_save_submission(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,p_visit_revision integer,p_unit_revision integer,p_answers jsonb,p_submit boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;f tw_identity.workflow_forms%rowtype;
begin
 if p_submit is null then raise exception 'Invalid submission command' using errcode='22023';end if;
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,'applicant');
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found then raise exception 'Step unavailable' using errcode='42501';end if;
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=p_unit for update;
 if not found then raise exception 'Submission unavailable' using errcode='42501';end if;
 if v.revision is distinct from p_visit_revision or u.revision is distinct from p_unit_revision or greatest(v.revision,s.revision,u.revision)>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 if u.state not in ('awaiting_submission','draft') or (u.kind='primary' and s.state<>'awaiting_submission') or (u.kind='additional' and s.state<>'in_review') then raise exception 'Submission unavailable' using errcode='42501';end if;
 select * into strict f from tw_identity.workflow_forms where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id and id=u.form_id and purpose=u.kind;
 perform tw_identity.workflow_validate_answers(f.definition,p_answers,p_submit);
 update tw_identity.workflow_submission_units set answers=p_answers,state=case when p_submit then 'submitted' else 'draft' end,submitted_at=case when p_submit then clock_timestamp() else null end,revision=revision+1 where id=u.id returning * into u;
 update tw_identity.workflow_visits set revision=revision+1 where id=v.id returning * into v;
 if p_submit then
  if u.kind='primary' then
   update tw_identity.workflow_step_instances set state='in_review',revision=revision+1 where id=s.id returning * into s;
  else
   update tw_identity.workflow_step_instances set revision=revision+1 where id=s.id returning * into s;
  end if;
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,submission_unit_id) values(v.org_id,v.id,'submission_received',u.id);
  if u.kind='primary' then insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'status_changed','in_review');end if;
 end if;
 return tw_identity.workflow_unit_receipt(v,s,u);
end $$;

create function tw_identity.workflow_request_additional(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_visit_revision integer,p_form uuid,p_key uuid,p_required boolean,p_instructions text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;
begin
 if p_key is null or p_required is null or p_visit_revision is null or p_visit_revision<1 or p_instructions is null or length(p_instructions)>2000 then raise exception 'Invalid request' using errcode='22023';end if;
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,'staff');
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found or s.state<>'in_review' then raise exception 'Step unavailable' using errcode='42501';end if;
 select * into u from tw_identity.workflow_submission_units where step_instance_id=s.id and request_key=p_key for update;
 if found then
  if u.kind<>'additional' or u.requested_by is distinct from a or u.form_id is distinct from p_form or u.required is distinct from p_required or u.request_instructions is distinct from p_instructions or u.request_visit_revision is distinct from p_visit_revision then raise exception 'Request key conflict' using errcode='40001';end if;
  return tw_identity.workflow_unit_receipt(v,s,u);
 end if;
 if v.revision is distinct from p_visit_revision or greatest(v.revision,s.revision)>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 if not exists(select 1 from tw_identity.workflow_steps where org_id=v.org_id and group_id=v.group_id and version=v.version and id=s.step_id and allow_additional)
 or not exists(select 1 from tw_identity.workflow_forms where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id and id=p_form and purpose='additional') then raise exception 'Additional submission unavailable' using errcode='42501';end if;
 insert into tw_identity.workflow_submission_units(org_id,group_id,version,visit_id,step_id,step_instance_id,form_id,kind,required,requested_by,request_key,request_instructions,request_visit_revision)
 values(v.org_id,v.group_id,v.version,v.id,s.step_id,s.id,p_form,'additional',p_required,a,p_key,p_instructions,p_visit_revision) returning * into u;
 update tw_identity.workflow_visits set revision=revision+1 where id=v.id returning * into v;
 update tw_identity.workflow_step_instances set revision=revision+1 where id=s.id returning * into s;
 insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,submission_unit_id) values(v.org_id,v.id,'submission_requested',u.id);
 return tw_identity.workflow_unit_receipt(v,s,u);
end $$;

create function tw_identity.workflow_accept_submission(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,p_visit_revision integer,p_unit_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;
begin
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,'staff');
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found or s.state<>'in_review' then raise exception 'Step unavailable' using errcode='42501';end if;
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=p_unit for update;
 if not found or u.state<>'submitted' then raise exception 'Submission unavailable' using errcode='42501';end if;
 if v.revision is distinct from p_visit_revision or u.revision is distinct from p_unit_revision or greatest(v.revision,s.revision,u.revision)>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 update tw_identity.workflow_submission_units set state='accepted',revision=revision+1 where id=u.id returning * into u;
 update tw_identity.workflow_visits set revision=revision+1 where id=v.id returning * into v;
 update tw_identity.workflow_step_instances set revision=revision+1 where id=s.id returning * into s;
 insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,submission_unit_id) values(v.org_id,v.id,'submission_accepted',u.id);
 return tw_identity.workflow_unit_receipt(v,s,u);
end $$;
-- Full readiness, not a paginated UI count. Primary and all required requests
-- must be accepted. Optional unresolved requests do not themselves block.
-- The transition command must explicitly dispose of open optional requests.
create function tw_identity.workflow_step_ready(p_visit uuid,p_step uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.workflow_step_instances where visit_id=p_visit and id=p_step and state='in_review')
 and exists(select 1 from tw_identity.workflow_submission_units where visit_id=p_visit and step_instance_id=p_step and kind='primary' and state='accepted')
 and not exists(select 1 from tw_identity.workflow_submission_units where visit_id=p_visit and step_instance_id=p_step and required and state<>'accepted')
 and not exists(select 1 from tw_identity.workflow_owner_deletions where visit_id=p_visit)
$$;
-- Scoped read-back after a lost command response. Staff may see the request
-- state but not the applicant's unsubmitted draft answers. Later history
-- projections will handle closed/transferred visits separately.
create function tw_identity.workflow_unit_detail(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,p_access text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;f tw_identity.workflow_forms%rowtype;
begin
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,p_access);
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step;
 if not found then raise exception 'Step unavailable' using errcode='42501';end if;
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=p_unit;
 if not found then raise exception 'Submission unavailable' using errcode='42501';end if;
 select * into strict f from tw_identity.workflow_forms where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id and id=u.form_id and purpose=u.kind;
 return jsonb_build_object('progress',tw_identity.workflow_unit_receipt(v,s,u),'form',f.definition,
 'answers',case when p_access='applicant' or u.state in ('submitted','accepted') then u.answers else null end,
 'requestInstructions',u.request_instructions,'readyToProceed',tw_identity.workflow_step_ready(v.id,s.id));
end $$;
revoke all on function tw_identity.workflow_unit_detail(uuid,uuid,uuid,uuid,uuid,uuid,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
revoke all on function tw_identity.workflow_require_lifecycle(),tw_identity.workflow_validate_answers(jsonb,jsonb,boolean),tw_identity.workflow_unit_receipt(tw_identity.workflow_visits,tw_identity.workflow_step_instances,tw_identity.workflow_submission_units),tw_identity.workflow_visit_context(uuid,uuid,uuid,uuid,text),tw_identity.workflow_open_step(tw_identity.workflow_visits,uuid,integer),tw_identity.workflow_start(uuid,uuid,integer,uuid),tw_identity.workflow_save_submission(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,jsonb,boolean),tw_identity.workflow_request_additional(uuid,uuid,uuid,uuid,uuid,integer,uuid,uuid,boolean,text),tw_identity.workflow_accept_submission(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer),tw_identity.workflow_step_ready(uuid,uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
