-- D3 live staff assignments, version-scoped, default all. No public grants.
begin;
alter table tw_identity.data_intake_gate add column workflow_step_assignment_enabled boolean not null default false;
create table tw_identity.workflow_step_assignments(
 org_id uuid not null,group_id uuid not null,version integer not null,principal_id uuid not null references tw_identity.principals(id),
 mode text not null check(mode in ('all','selected')),
 step_ids uuid[] not null,
 changed_by uuid not null references tw_identity.principals(id),changed_at timestamptz not null default clock_timestamp(),
 primary key(org_id,group_id,version,principal_id),
 foreign key(org_id,group_id,version) references tw_identity.workflow_versions(org_id,group_id,version),
 check(array_position(step_ids,null) is null and (mode='selected' or cardinality(step_ids)=0))
);
alter table tw_identity.workflow_step_assignments enable row level security;
revoke all on tw_identity.workflow_step_assignments from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Missing row => all steps, but never overrides role or membership.
-- Owner is always authorized. Restrictions remain in effect if the
-- management gate is disabled; a revoked grant cannot regain access here.
create function tw_identity.workflow_staff_step_allowed(p_org uuid,p_group uuid,p_version integer,p_step uuid,p_actor uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.groups g join tw_identity.group_grants gg on gg.org_id=g.org_id and gg.group_id=g.id and gg.principal_id=p_actor
 join tw_identity.workflow_steps s on s.org_id=g.org_id and s.group_id=g.id and s.version=p_version and s.id=p_step
 join tw_identity.workflow_versions w on (w.org_id,w.group_id,w.version)=(s.org_id,s.group_id,s.version)
 left join tw_identity.workflow_step_assignments a on (a.org_id,a.group_id,a.version,a.principal_id)=(s.org_id,s.group_id,s.version,p_actor)
 where g.org_id=p_org and g.id=p_group and g.status='active' and w.sealed_at is not null
 and tw_identity.member_of(p_org,p_actor)
 and ((gg.preset='Owner' and g.owner_id=p_actor) or (gg.preset in ('Manager','Processor','Approver') and g.owner_id<>p_actor and (a.mode is null or a.mode='all' or p_step=any(a.step_ids)))))
$$;
create function tw_identity.workflow_require_staff_step(v tw_identity.workflow_visits,s tw_identity.workflow_step_instances) returns void
language plpgsql security definer set search_path='' as $$
begin
 if s.visit_id is distinct from v.id or (s.org_id,s.group_id,s.version) is distinct from (v.org_id,v.group_id,v.version)
 or tw_identity.workflow_staff_step_allowed(v.org_id,v.group_id,v.version,s.step_id,tw_identity.actor()) is distinct from true
 then raise exception 'Step access denied' using errcode='42501';end if;
end $$;
-- Owners can change live assignments without republishing requirements.
-- Group revision and org/group locks serialize changes with processing.
create function tw_identity.workflow_set_step_assignment(p_org uuid,p_group uuid,p_version integer,p_staff uuid,p_revision integer,p_mode text,p_steps uuid[]) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();g tw_identity.groups%rowtype;canonical uuid[];role_name text;
begin
 perform tw_identity.workflow_require_lifecycle();
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_step_assignment_enabled for share;
 if not found then raise exception 'Step assignment unavailable' using errcode='42501';end if;
 if p_mode is null or p_mode not in ('all','selected') or p_steps is null or array_position(p_steps,null) is not null
 or coalesce(array_ndims(p_steps),1)<>1 or (p_mode='all' and cardinality(p_steps)<>0) or p_revision is null or p_revision<1 then raise exception 'Invalid step selection' using errcode='22023';end if;
 perform tw_identity.group_directory_lock(p_org,a);
 select * into g from tw_identity.groups where org_id=p_org and id=p_group for update;
 if not found or g.status='archived' or g.owner_id is distinct from a or tw_identity.data_staff_role(p_org,p_group,a) is distinct from 'Owner' then raise exception 'Access denied' using errcode='42501';end if;
 if p_staff is null or p_staff=a or not tw_identity.member_of(p_org,p_staff) then raise exception 'Staff unavailable' using errcode='42501';end if;
 select preset into role_name from tw_identity.group_grants where org_id=p_org and group_id=p_group and principal_id=p_staff;
 if not found or role_name not in ('Manager','Processor','Approver') then raise exception 'Staff unavailable' using errcode='42501';end if;
 if g.revision is distinct from p_revision or g.revision>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 if not exists(select 1 from tw_identity.workflow_versions where org_id=p_org and group_id=p_group and version=p_version and sealed_at is not null) then raise exception 'Version unavailable' using errcode='42501';end if;
 select coalesce(array_agg(id order by position),'{}'::uuid[]) into canonical from tw_identity.workflow_steps where org_id=p_org and group_id=p_group and version=p_version and id=any(p_steps);
 if cardinality(canonical)<>cardinality(p_steps) then raise exception 'Unknown or duplicate step' using errcode='22023';end if;
 insert into tw_identity.workflow_step_assignments(org_id,group_id,version,principal_id,mode,step_ids,changed_by)
 values(p_org,p_group,p_version,p_staff,p_mode,canonical,a)
 on conflict(org_id,group_id,version,principal_id) do update set mode=excluded.mode,step_ids=excluded.step_ids,changed_by=excluded.changed_by,changed_at=clock_timestamp();
 update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'workflow_step_assignment_changed',p_group,p_revision+1);
 return jsonb_build_object('groupId',p_group,'version',p_version,'principalId',p_staff,'mode',p_mode,'stepIds',to_jsonb(canonical),'revision',p_revision+1);
end $$;
-- Exact owner-only read-back, including default all. No roster-wide dump.
create function tw_identity.workflow_step_assignment_detail(p_org uuid,p_group uuid,p_version integer,p_staff uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();g tw_identity.groups%rowtype;sel tw_identity.workflow_step_assignments%rowtype;
begin
 perform tw_identity.workflow_require_lifecycle();
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_step_assignment_enabled for share;
 if not found then raise exception 'Step assignment unavailable' using errcode='42501';end if;
 perform tw_identity.group_directory_lock(p_org,a);
 select * into g from tw_identity.groups where org_id=p_org and id=p_group for update;
 if not found or g.status='archived' or g.owner_id is distinct from a or tw_identity.data_staff_role(p_org,p_group,a) is distinct from 'Owner' then raise exception 'Access denied' using errcode='42501';end if;
 if not exists(select 1 from tw_identity.group_grants where org_id=p_org and group_id=p_group and principal_id=p_staff and preset in ('Manager','Processor','Approver')) or not tw_identity.member_of(p_org,p_staff)
 or not exists(select 1 from tw_identity.workflow_versions where org_id=p_org and group_id=p_group and version=p_version and sealed_at is not null) then raise exception 'Selection unavailable' using errcode='42501';end if;
 select * into sel from tw_identity.workflow_step_assignments where org_id=p_org and group_id=p_group and version=p_version and principal_id=p_staff;
 return jsonb_build_object('groupId',p_group,'version',p_version,'principalId',p_staff,'mode',coalesce(sel.mode,'all'),'stepIds',to_jsonb(coalesce(sel.step_ids,'{}'::uuid[])),'revision',g.revision);
end $$;
-- Receipt redaction is rechecked even on replay after assignment changes.
-- Stored result is internal; never expose an unauthorized next-step unit.
create function tw_identity.workflow_staff_transition_projection(v tw_identity.workflow_visits,p jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.workflow_step_instances%rowtype;
begin
 if p->'next' is null or p->'next'='null'::jsonb then return p;end if;
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=(p#>>'{next,stepInstanceId}')::uuid;
 if not found or tw_identity.workflow_staff_step_allowed(v.org_id,v.group_id,v.version,s.step_id,tw_identity.actor()) is distinct from true then return jsonb_set(p,'{next}','null'::jsonb);end if;
 return p;
end $$;
-- Scope-safe summary for staff. Historical authorized steps remain
-- discoverable, but a nonassigned current step's IDs/title are redacted.
create function tw_identity.workflow_staff_visit_summary(v tw_identity.workflow_visits) returns jsonb
language plpgsql security definer set search_path='' as $$
declare p jsonb;s tw_identity.workflow_step_instances%rowtype;
begin
 p:=tw_identity.workflow_visit_summary(v);
 if p->'current' is null or p->'current'='null'::jsonb then return p;end if;
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=(p#>>'{current,stepInstanceId}')::uuid;
 if not found or tw_identity.workflow_staff_step_allowed(v.org_id,v.group_id,v.version,s.step_id,tw_identity.actor()) is distinct from true then return jsonb_set(p,'{current}','null'::jsonb);end if;
 return p;
end $$;
create or replace function tw_identity.workflow_request_additional(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_visit_revision integer,p_form uuid,p_key uuid,p_required boolean,p_instructions text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;
begin
 if p_key is null or p_required is null or p_visit_revision is null or p_visit_revision<1 or p_instructions is null or length(p_instructions)>2000 then raise exception 'Invalid request' using errcode='22023';end if;
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,'staff');
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found or s.state<>'in_review' then raise exception 'Step unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_staff_step(v,s);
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

create or replace function tw_identity.workflow_accept_submission(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,p_visit_revision integer,p_unit_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;
begin
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,'staff');
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found or s.state<>'in_review' then raise exception 'Step unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_staff_step(v,s);
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=p_unit for update;
 if not found or u.state<>'submitted' then raise exception 'Submission unavailable' using errcode='42501';end if;
 if v.revision is distinct from p_visit_revision or u.revision is distinct from p_unit_revision or greatest(v.revision,s.revision,u.revision)>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 update tw_identity.workflow_submission_units set state='accepted',revision=revision+1 where id=u.id returning * into u;
 update tw_identity.workflow_visits set revision=revision+1 where id=v.id returning * into v;
 update tw_identity.workflow_step_instances set revision=revision+1 where id=s.id returning * into s;
 insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,submission_unit_id) values(v.org_id,v.id,'submission_accepted',u.id);
 return tw_identity.workflow_unit_receipt(v,s,u);
end $$;

create or replace function tw_identity.workflow_unit_detail(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,p_access text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;f tw_identity.workflow_forms%rowtype;
begin
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,p_access);
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step;
 if not found then raise exception 'Step unavailable' using errcode='42501';end if;
 if p_access='staff' then perform tw_identity.workflow_require_staff_step(v,s);end if;
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=p_unit;
 if not found then raise exception 'Submission unavailable' using errcode='42501';end if;
 select * into strict f from tw_identity.workflow_forms where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id and id=u.form_id and purpose=u.kind;
 return jsonb_build_object('progress',tw_identity.workflow_unit_receipt(v,s,u),'form',f.definition,
 'answers',case when p_access='applicant' or u.state in ('submitted','accepted') then u.answers else null end,
 'requestInstructions',u.request_instructions,'readyToProceed',tw_identity.workflow_step_ready(v.id,s.id));
end $$;

create or replace function tw_identity.workflow_transition(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_route uuid,p_visit_revision integer,p_step_revision integer,p_key uuid,p_close_optional boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();j tw_identity.workflow_applications%rowtype;v tw_identity.workflow_visits%rowtype;
 s tw_identity.workflow_step_instances%rowtype;r tw_identity.workflow_routes%rowtype;prior tw_identity.workflow_transition_receipts%rowtype;
 n tw_identity.workflow_visits%rowtype;u tw_identity.workflow_submission_units%rowtype;ns tw_identity.workflow_step_instances%rowtype;
 role_name text;optional_count bigint;next_state text;result jsonb;
begin
 perform tw_identity.workflow_require_lifecycle();
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_transitions_enabled for share;
 if not found then raise exception 'Transitions unavailable' using errcode='42501';end if;
 if p_key is null or p_route is null or p_visit_revision is null or p_step_revision is null or p_visit_revision<1 or p_step_revision<1 or p_close_optional is null then raise exception 'Invalid transition command' using errcode='22023';end if;
 -- The shared organization lock serializes all group operations. Resolve the
 -- immutable route from the exact source scope before locking destination.
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 role_name:=tw_identity.data_staff_role(p_org,p_group,a);
 if role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 select rr.* into r from tw_identity.workflow_routes rr join tw_identity.workflow_visits vv
 on (rr.org_id,rr.group_id,rr.version)=(vv.org_id,vv.group_id,vv.version)
 join tw_identity.workflow_step_instances ss on ss.visit_id=vv.id and ss.step_id=rr.step_id
 where vv.org_id=p_org and vv.group_id=p_group and vv.application_id=p_application and vv.id=p_visit and ss.id=p_step and rr.id=p_route
 and exists(select 1 from tw_identity.workflow_versions w where w.org_id=vv.org_id and w.group_id=vv.group_id and w.version=vv.version and w.sealed_at is not null);
 if not found then raise exception 'Route unavailable' using errcode='42501';end if;
 if r.kind<>'next_step' and role_name not in ('Owner','Manager','Approver') then raise exception 'Decision authority required' using errcode='42501';end if;
 if r.kind='next_group' then
  perform 1 from tw_identity.groups where org_id=p_org and id=r.target_group_id for update;
  if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 end if;
 select * into j from tw_identity.workflow_applications where org_id=p_org and id=p_application for update;
 if not found or j.applicant_id=a then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.workflow_visits where org_id=p_org and group_id=p_group and application_id=j.id and id=p_visit for update;
 if not found then raise exception 'Visit unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_visit_mutable(v.id);
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found or s.step_id is distinct from r.step_id or s.version is distinct from r.version then raise exception 'Step unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_staff_step(v,s);
 select * into prior from tw_identity.workflow_transition_receipts where visit_id=v.id and request_key=p_key;
 if found then
  if prior.actor_id is distinct from a or prior.step_instance_id is distinct from s.id or prior.route_id is distinct from r.id
   or prior.original_visit_revision is distinct from p_visit_revision or prior.original_step_revision is distinct from p_step_revision or prior.close_optional is distinct from p_close_optional
  then raise exception 'Transition key conflict' using errcode='40001';end if;
  return tw_identity.workflow_staff_transition_projection(v,prior.receipt);
 end if;
 if v.state<>'active' or s.state<>'in_review' then raise exception 'Transition unavailable' using errcode='42501';end if;
 if v.revision is distinct from p_visit_revision or s.revision is distinct from p_step_revision or greatest(v.revision,s.revision)>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 if not tw_identity.workflow_step_ready(v.id,s.id) then raise exception 'Required submissions not accepted' using errcode='42501';end if;
 if tw_identity.workflow_route_operational(v,s,r,j.applicant_id,role_name) is distinct from true then raise exception 'Route unavailable for current application' using errcode='42501';end if;
 select count(*) into optional_count from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft','submitted');
 if optional_count>0 and not p_close_optional then raise exception 'Explicit optional closure required' using errcode='22023';end if;
 if exists(select 1 from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft') and revision>=2147483647) then raise exception 'Revision exhausted' using errcode='40001';end if;
 -- Record dispositions even for already submitted optional content, retaining
 -- original answers and timestamps. Unsubmitted units become cancelled.
 insert into tw_identity.workflow_optional_closures(visit_id,submission_id,closed_by)
 select v.id,id,a from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft','submitted');
 update tw_identity.workflow_submission_units set state='cancelled',revision=revision+1 where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft');
 next_state:=case r.kind when 'reject' then 'rejected' else 'completed' end;
 update tw_identity.workflow_step_instances set state=next_state,revision=revision+1 where id=s.id returning * into s;
 update tw_identity.workflow_visits set revision=revision+1,state=case r.kind when 'approve' then 'approved' when 'reject' then 'rejected' when 'next_group' then 'transferred' else 'active' end where id=v.id returning * into v;
 if r.kind='next_step' then
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'step_changed','completed');
  u:=tw_identity.workflow_open_step(v,r.target_step_id,s.sequence+1);
  select * into strict ns from tw_identity.workflow_step_instances where id=u.step_instance_id;
 elsif r.kind='next_group' then
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'group_changed','transferred');
  insert into tw_identity.workflow_visits(org_id,application_id,group_id,version,visit_number) values(v.org_id,v.application_id,r.target_group_id,r.target_version,v.visit_number+1) returning * into n;
  u:=tw_identity.workflow_open_step(n,r.target_step_id,1);
 else
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status) values(v.org_id,v.id,'status_changed',v.state);
 end if;
 result:=jsonb_build_object('applicationId',v.application_id,'visitId',v.id,'visitRevision',v.revision,'stepInstanceId',s.id,'stepRevision',s.revision,
 'routeId',r.id,'outcome',r.kind,'visitState',v.state,'stepState',s.state,'optionalClosed',optional_count,
 'next',case when r.kind='next_step' then tw_identity.workflow_unit_receipt(v,ns,u) else null end);
 insert into tw_identity.workflow_transition_receipts(org_id,visit_id,step_instance_id,request_key,actor_id,route_id,original_visit_revision,original_step_revision,close_optional,receipt)
 values(p_org,v.id,s.id,p_key,a,r.id,p_visit_revision,p_step_revision,p_close_optional,result);
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,p_org,'workflow_transition_'||r.kind,v.id);
 return tw_identity.workflow_staff_transition_projection(v,result);
end $$;

create or replace function tw_identity.workflow_available_routes(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;j tw_identity.workflow_applications%rowtype;r tw_identity.workflow_routes%rowtype;
 a uuid:=tw_identity.actor();role_name text;items jsonb:='[]';optional_count bigint;ready boolean;w tw_identity.workflow_versions%rowtype;rg jsonb;
begin
 v:=tw_identity.workflow_visit_context(p_org,p_group,p_application,p_visit,'staff');
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_transitions_enabled for share;
 if not found then raise exception 'Transitions unavailable' using errcode='42501';end if;
 select * into strict j from tw_identity.workflow_applications where id=v.application_id and org_id=v.org_id;
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step for update;
 if not found or s.state<>'in_review' then raise exception 'Step unavailable' using errcode='42501';end if;
 perform tw_identity.workflow_require_staff_step(v,s);
 role_name:=tw_identity.data_staff_role(p_org,p_group,a);
 select * into strict w from tw_identity.workflow_versions where org_id=v.org_id and group_id=v.group_id and version=v.version and sealed_at is not null;
 if w.guidance_definition is not null then perform tw_identity.workflow_require_guidance();end if;
 select count(*) into optional_count from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft','submitted');
 ready:=tw_identity.workflow_step_ready(v.id,s.id) and greatest(v.revision,s.revision)<2147483647;
 if ready and not exists(select 1 from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft') and revision>=2147483647) then
  for r in select * from tw_identity.workflow_routes where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id order by id loop
   if tw_identity.workflow_route_operational(v,s,r,j.applicant_id,role_name) is distinct from true then continue;end if;
   select z.value into rg from jsonb_array_elements(coalesce(w.guidance_definition->'steps','[]'::jsonb)) g cross join lateral jsonb_array_elements(g.value->'routes') z where g.value->>'stepId'=s.step_id::text and z.value->>'routeId'=r.id::text;
   items:=items||jsonb_build_array(jsonb_build_object('routeId',r.id,'kind',r.kind,'targetGroupId',r.target_group_id,'targetVersion',r.target_version,'targetStepId',r.target_step_id,
    'defaultDirections',coalesce(rg->'directions','""'::jsonb),'allowDocuments',coalesce(rg->'allowDocuments','false'::jsonb)));

  end loop;
 end if;
 return jsonb_build_object('applicationId',v.application_id,'visitId',v.id,'stepInstanceId',s.id,'visitRevision',v.revision,'stepRevision',s.revision,'ready',ready,'optionalOpen',optional_count,'outcomeDocumentsAvailable',false,'routes',items);
end $$;

create or replace function tw_identity.workflow_history_context(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_access text) returns tw_identity.workflow_visits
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
 if p_access='staff' and not exists(select 1 from tw_identity.workflow_step_instances s where s.visit_id=v.id and tw_identity.workflow_staff_step_allowed(v.org_id,v.group_id,v.version,s.step_id,a)) then raise exception 'Visit unavailable' using errcode='42501';end if;
 return v;
end $$;

create or replace function tw_identity.workflow_group_visits(p_org uuid,p_group uuid,p_after uuid,p_limit integer) returns jsonb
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
 and not exists(select 1 from tw_identity.workflow_owner_deletions d where d.visit_id=q.id)
 and exists(select 1 from tw_identity.workflow_step_instances s where s.visit_id=q.id and tw_identity.workflow_staff_step_allowed(q.org_id,q.group_id,q.version,s.step_id,a)) order by q.id limit lim+1 loop
  if n=lim then more:=true;exit;end if;
  items:=items||jsonb_build_array(tw_identity.workflow_staff_visit_summary(v));n:=n+1;last_id:=v.id;
 end loop;
 return jsonb_build_object('groupId',p_group,'items',items,'nextAfter',case when more then last_id else null end);
end $$;

create or replace function tw_identity.workflow_visit_steps(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_access text,p_after integer,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s record;lim integer:=tw_identity.workflow_page_limit(p_limit);items jsonb:='[]';n integer:=0;last_seq integer;more boolean:=false;
begin
 v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 if p_after is not null and p_after<1 then raise exception 'Invalid cursor' using errcode='22023';end if;
 for s in select q.*,d.title from tw_identity.workflow_step_instances q join tw_identity.workflow_steps d on (d.org_id,d.group_id,d.version,d.id)=(q.org_id,q.group_id,q.version,q.step_id)
 where q.visit_id=v.id and (p_after is null or q.sequence>p_after) and (p_access='applicant' or tw_identity.workflow_staff_step_allowed(v.org_id,v.group_id,v.version,q.step_id,tw_identity.actor())) order by q.sequence limit lim+1 loop
  if n=lim then more:=true;exit;end if;
  items:=items||jsonb_build_array(jsonb_build_object('stepInstanceId',s.id,'stepId',s.step_id,'title',s.title,'sequence',s.sequence,'revision',s.revision,'state',s.state));
  n:=n+1;last_seq:=s.sequence;
 end loop;
 return jsonb_build_object('visit',case when p_access='staff' then tw_identity.workflow_staff_visit_summary(v) else tw_identity.workflow_visit_summary(v) end,'items',items,'nextAfter',case when more then last_seq else null end);
end $$;

create or replace function tw_identity.workflow_step_units(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_access text,p_after uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u record;lim integer:=tw_identity.workflow_page_limit(p_limit);items jsonb:='[]';n integer:=0;last_id uuid;more boolean:=false;
begin
 v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step;
 if not found then raise exception 'Step unavailable' using errcode='42501';end if;
 if p_access='staff' then perform tw_identity.workflow_require_staff_step(v,s);end if;
 for u in select q.*,f.definition->>'title' as title,exists(select 1 from tw_identity.workflow_optional_closures x where x.visit_id=q.visit_id and x.submission_id=q.id) as optional_closed
 from tw_identity.workflow_submission_units q join tw_identity.workflow_forms f on (f.org_id,f.group_id,f.version,f.step_id,f.id)=(q.org_id,q.group_id,q.version,q.step_id,q.form_id)
 where q.visit_id=v.id and q.step_instance_id=s.id and (p_after is null or q.id>p_after) order by q.id limit lim+1 loop
  if n=lim then more:=true;exit;end if;
  items:=items||jsonb_build_array(jsonb_build_object('submissionId',u.id,'title',u.title,'kind',u.kind,'required',u.required,'revision',u.revision,'state',u.state,'optionalClosed',u.optional_closed,'requestInstructions',u.request_instructions,'submittedAt',u.submitted_at));
  n:=n+1;last_id:=u.id;
 end loop;
 return jsonb_build_object('visitId',v.id,'stepInstanceId',s.id,'visitRevision',v.revision,'stepRevision',s.revision,'items',items,'nextAfter',case when more then last_id else null end);
end $$;

create or replace function tw_identity.workflow_history_unit_detail(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,p_access text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;f tw_identity.workflow_forms%rowtype;
begin
 v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step;
 if not found then raise exception 'Step unavailable' using errcode='42501';end if;
 if p_access='staff' then perform tw_identity.workflow_require_staff_step(v,s);end if;
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=p_unit;
 if not found then raise exception 'Submission unavailable' using errcode='42501';end if;
 select * into strict f from tw_identity.workflow_forms where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id and id=u.form_id and purpose=u.kind;
 return jsonb_build_object('progress',tw_identity.workflow_unit_receipt(v,s,u),'form',f.definition,
 'answers',case when p_access='applicant' or u.state in ('submitted','accepted') then u.answers else null end,
 'requestInstructions',u.request_instructions,'readyToProceed',v.state='active' and tw_identity.workflow_step_ready(v.id,s.id));
end $$;

create or replace function tw_identity.workflow_chat_page(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_access text,p_before bigint,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();v tw_identity.workflow_visits%rowtype;e tw_identity.workflow_chat_entries%rowtype;lim integer:=tw_identity.workflow_page_limit(p_limit);items jsonb:='[]';n integer:=0;last_seq bigint;more boolean:=false;open_step uuid;
begin
 perform tw_identity.workflow_require_chat();
 v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 if p_before is not null and (p_before<1 or p_before>9007199254740991) then raise exception 'Invalid cursor' using errcode='22023';end if;
 for e in select q.* from tw_identity.workflow_chat_entries q where q.visit_id=v.id and (p_before is null or q.entry_sequence<p_before) and (p_access='applicant' or exists(select 1 from tw_identity.workflow_step_instances s where s.visit_id=v.id and s.id=q.step_instance_id and tw_identity.workflow_staff_step_allowed(v.org_id,v.group_id,v.version,s.step_id,a))) order by q.entry_sequence desc limit lim+1 loop
  if n=lim then more:=true;exit;end if;
  items:=items||jsonb_build_array(tw_identity.workflow_chat_projection(e,a));n:=n+1;last_seq:=e.entry_sequence;
 end loop;
 if v.state='active' then select id into open_step from tw_identity.workflow_step_instances where visit_id=v.id and state in ('awaiting_submission','in_review') and (p_access='applicant' or tw_identity.workflow_staff_step_allowed(v.org_id,v.group_id,v.version,step_id,a));end if;
 return jsonb_build_object('visitId',v.id,'applicationId',v.application_id,'visitRevision',v.revision,'visitState',v.state,'currentStepInstanceId',open_step,
 'canSend',open_step is not null,'items',items,'nextBefore',case when more then last_seq else null end);
end $$;

create or replace function tw_identity.workflow_chat_send(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_access text,p_key uuid,p_body text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();v tw_identity.workflow_visits%rowtype;e tw_identity.workflow_chat_entries%rowtype;s tw_identity.workflow_step_instances%rowtype;
begin
 perform tw_identity.workflow_require_chat();
 if p_key is null or p_step is null or p_body is null or length(p_body)>2000 or p_body !~ '[^[:space:]]' then raise exception 'Invalid message' using errcode='22023';end if;
 v:=tw_identity.workflow_history_context(p_org,p_group,p_application,p_visit,p_access);
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=p_step;
 if not found then raise exception 'Step unavailable' using errcode='42501';end if;
 if p_access='staff' then perform tw_identity.workflow_require_staff_step(v,s);end if;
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

revoke all on function tw_identity.workflow_staff_step_allowed(uuid,uuid,integer,uuid,uuid),tw_identity.workflow_require_staff_step(tw_identity.workflow_visits,tw_identity.workflow_step_instances),tw_identity.workflow_set_step_assignment(uuid,uuid,integer,uuid,integer,text,uuid[]),tw_identity.workflow_step_assignment_detail(uuid,uuid,integer,uuid),tw_identity.workflow_staff_transition_projection(tw_identity.workflow_visits,jsonb),tw_identity.workflow_staff_visit_summary(tw_identity.workflow_visits) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
