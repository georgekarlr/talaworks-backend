-- Private D3.5 accepted-primary compound route enforcement.
-- Advanced admission and visit creation remain blocked independently.
begin;
alter table tw_identity.data_intake_gate add column workflow_advanced_routes_enabled boolean not null default false;
create function tw_identity.workflow_require_advanced_routes() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_advanced_routes_enabled for share;
 if not found then raise exception 'Advanced routes unavailable' using errcode='42501';end if;
end $$;

create or replace function tw_identity.workflow_route_matches(v tw_identity.workflow_visits,s tw_identity.workflow_step_instances,p_route uuid) returns boolean
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;g jsonb;c jsonb;q jsonb;u tw_identity.workflow_submission_units%rowtype;ctx jsonb;visibility jsonb;
begin
 if s.visit_id is distinct from v.id or s.org_id is distinct from v.org_id or s.group_id is distinct from v.group_id or s.version is distinct from v.version then return false;end if;
 if not exists(select 1 from tw_identity.workflow_routes where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id and id=p_route) then return false;end if;
 select * into w from tw_identity.workflow_versions where org_id=v.org_id and group_id=v.group_id and version=v.version and sealed_at is not null;
 if not found then return false;end if;
 if w.advanced_conditions is not null then
  -- No legacy fall-through, even for a version with no legacy guidance.
  perform tw_identity.workflow_require_advanced_routes();
  if w.guidance_definition is not null then perform tw_identity.workflow_require_guidance();end if;
  select * into u from tw_identity.workflow_submission_units where org_id=v.org_id and group_id=v.group_id and version=v.version and visit_id=v.id and step_id=s.step_id and step_instance_id=s.id and kind='primary' and state='accepted' for update;
  if not found then return false;end if;
  ctx:=tw_identity.workflow_unit_condition_context(u);
  if ctx is null or u.submitted_visibility is null then return false;end if;
  visibility:=tw_identity.workflow_unit_visibility(u,u.answers,true);
  if visibility is null or visibility is distinct from u.submitted_visibility then return false;end if;
  return coalesce(tw_identity.workflow_conditional_routes(ctx->'form',ctx->'conditions',ctx->'routeIds',u.answers) ? p_route::text,false);
 end if;
 if w.guidance_definition is null then return true;end if;
 perform tw_identity.workflow_require_guidance();
 select e.value into g from jsonb_array_elements(w.guidance_definition->'steps') e where e.value->>'stepId'=s.step_id::text;
 if not found then return false;end if;
 c:=g->'condition';
 if c='null'::jsonb then return true;end if;
 if jsonb_typeof(c) is distinct from 'object' then return false;end if;
 select * into u from tw_identity.workflow_submission_units where org_id=v.org_id and group_id=v.group_id and version=v.version and visit_id=v.id and step_id=s.step_id and step_instance_id=s.id and kind='primary' and state='accepted' for update;
 if not found then return false;end if;
 select e.value into q from jsonb_array_elements(c->'choices') e where e.value->'optionId'=u.answers->(c->>'fieldId');
 if not found then return false;end if;
 return coalesce((q->'routeIds') ? p_route::text,false);
end $$;

create function tw_identity.workflow_transfer_admitted(r tw_identity.workflow_routes) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.workflow_admissions x join tw_identity.workflow_versions y using(org_id,group_id,version) where x.org_id=r.org_id and x.group_id=r.target_group_id and x.version=r.target_version and y.sealed_at is not null and y.advanced_conditions is null
    and (y.guidance_definition is null or exists(select 1 from tw_identity.data_intake_gate where singleton and workflow_guidance_enabled)))
$$;
revoke all on function tw_identity.workflow_transfer_admitted(tw_identity.workflow_routes)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

create or replace function tw_identity.workflow_route_operational(v tw_identity.workflow_visits,s tw_identity.workflow_step_instances,r tw_identity.workflow_routes,p_applicant uuid,p_role text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if (r.org_id,r.group_id,r.version,r.step_id) is distinct from (v.org_id,v.group_id,v.version,s.step_id)
 or p_role is null or p_role not in ('Owner','Manager','Processor','Approver')
 or (r.kind<>'next_step' and p_role not in ('Owner','Manager','Approver')) then return false;end if;
 if tw_identity.workflow_route_matches(v,s,r.id) is distinct from true then return false;end if;
 if r.kind='next_group' then
  return v.visit_number<2147483647
   and tw_identity.workflow_route_is_accepted(v.org_id,v.group_id,v.version,s.step_id,r.id)
   and tw_identity.workflow_destination_eligible(v.org_id,r.target_group_id,p_applicant)
   and tw_identity.workflow_transfer_admitted(r)
   and not exists(select 1 from tw_identity.intake_rule_versions where org_id=v.org_id and group_id=r.target_group_id)
   and not exists(select 1 from tw_identity.workflow_visits q join tw_identity.workflow_applications z on z.id=q.application_id where q.org_id=v.org_id and q.group_id=r.target_group_id and z.applicant_id=p_applicant);
 elsif r.kind='next_step' then
  return s.sequence<2147483647 and exists(select 1 from tw_identity.workflow_steps x join tw_identity.workflow_steps y using(org_id,group_id,version) where x.org_id=v.org_id and x.group_id=v.group_id and x.version=v.version and x.id=r.target_step_id and y.id=s.step_id and x.position>y.position);
 end if;
 return r.kind in ('approve','reject');
end $$;

create or replace function tw_identity.workflow_transition(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_route uuid,p_visit_revision integer,p_step_revision integer,p_key uuid,p_close_optional boolean,p_direction_mode text,p_directions text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();j tw_identity.workflow_applications%rowtype;v tw_identity.workflow_visits%rowtype;
 s tw_identity.workflow_step_instances%rowtype;r tw_identity.workflow_routes%rowtype;prior tw_identity.workflow_transition_receipts%rowtype;
 n tw_identity.workflow_visits%rowtype;u tw_identity.workflow_submission_units%rowtype;ns tw_identity.workflow_step_instances%rowtype;
 role_name text;optional_count bigint;next_state text;result jsonb;effective_directions text;event_id uuid;w tw_identity.workflow_versions%rowtype;
begin
 perform tw_identity.workflow_require_lifecycle();
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_transitions_enabled for share;
 if not found then raise exception 'Transitions unavailable' using errcode='42501';end if;
 if p_key is null or p_route is null or p_visit_revision is null or p_step_revision is null or p_visit_revision<1 or p_step_revision<1 or p_close_optional is null then raise exception 'Invalid transition command' using errcode='22023';end if;
 perform tw_identity.workflow_validate_direction_request(p_direction_mode,p_directions);
 if p_direction_mode<>'none' then perform tw_identity.workflow_require_outcome_directions();end if;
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
 and exists(select 1 from tw_identity.workflow_versions sealed where sealed.org_id=vv.org_id and sealed.group_id=vv.group_id and sealed.version=vv.version and sealed.sealed_at is not null);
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
 select * into strict w from tw_identity.workflow_versions where org_id=v.org_id and group_id=v.group_id and version=v.version and sealed_at is not null;
 if w.advanced_conditions is not null then
  perform tw_identity.workflow_require_advanced_routes();
  if w.guidance_definition is not null then perform tw_identity.workflow_require_guidance();end if;
 end if;
 select * into prior from tw_identity.workflow_transition_receipts where visit_id=v.id and request_key=p_key;
 if found then
  if prior.actor_id is distinct from a or prior.step_instance_id is distinct from s.id or prior.route_id is distinct from r.id
   or prior.original_visit_revision is distinct from p_visit_revision or prior.original_step_revision is distinct from p_step_revision or prior.close_optional is distinct from p_close_optional or prior.direction_mode is distinct from p_direction_mode or prior.request_directions is distinct from p_directions
  then raise exception 'Transition key conflict' using errcode='40001';end if;
  return tw_identity.workflow_staff_transition_projection(v,prior.receipt);
 end if;
 if v.state<>'active' or s.state<>'in_review' then raise exception 'Transition unavailable' using errcode='42501';end if;
 if v.revision is distinct from p_visit_revision or s.revision is distinct from p_step_revision or greatest(v.revision,s.revision)>=2147483647 then raise exception 'Revision conflict' using errcode='40001';end if;
 if not tw_identity.workflow_step_ready(v.id,s.id) then raise exception 'Required submissions not accepted' using errcode='42501';end if;
 if tw_identity.workflow_route_operational(v,s,r,j.applicant_id,role_name) is distinct from true then raise exception 'Route unavailable for current application' using errcode='42501';end if;
 select * into strict w from tw_identity.workflow_versions where org_id=v.org_id and group_id=v.group_id and version=v.version and sealed_at is not null;
 effective_directions:=case p_direction_mode when 'custom' then p_directions when 'default' then (select rg.value->>'directions' from jsonb_array_elements(coalesce(w.guidance_definition->'steps','[]'::jsonb)) g cross join lateral jsonb_array_elements(g.value->'routes') rg where g.value->>'stepId'=s.step_id::text and rg.value->>'routeId'=r.id::text) else null end;
 if effective_directions is not null and effective_directions !~ '[^[:space:]]' then effective_directions:=null;end if;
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
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status,outcome_directions) values(v.org_id,v.id,'step_changed','completed',effective_directions) returning id into event_id;
  u:=tw_identity.workflow_open_step(v,r.target_step_id,s.sequence+1);
  select * into strict ns from tw_identity.workflow_step_instances where id=u.step_instance_id;
 elsif r.kind='next_group' then
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status,outcome_directions) values(v.org_id,v.id,'group_changed','transferred',effective_directions) returning id into event_id;
  insert into tw_identity.workflow_visits(org_id,application_id,group_id,version,visit_number) values(v.org_id,v.application_id,r.target_group_id,r.target_version,v.visit_number+1) returning * into n;
  u:=tw_identity.workflow_open_step(n,r.target_step_id,1);
 else
  insert into tw_identity.workflow_chat_entries(org_id,visit_id,kind,official_status,outcome_directions) values(v.org_id,v.id,'status_changed',v.state,effective_directions) returning id into event_id;
 end if;
 result:=jsonb_build_object('applicationId',v.application_id,'visitId',v.id,'visitRevision',v.revision,'stepInstanceId',s.id,'stepRevision',s.revision,
 'routeId',r.id,'outcome',r.kind,'visitState',v.state,'stepState',s.state,'optionalClosed',optional_count,
 'next',case when r.kind='next_step' then tw_identity.workflow_unit_receipt(v,ns,u) else null end);
 insert into tw_identity.workflow_transition_receipts(org_id,visit_id,step_instance_id,request_key,actor_id,route_id,original_visit_revision,original_step_revision,close_optional,receipt,direction_mode,request_directions,outcome_event_id)
 values(p_org,v.id,s.id,p_key,a,r.id,p_visit_revision,p_step_revision,p_close_optional,result,p_direction_mode,p_directions,event_id);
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
 if w.advanced_conditions is not null then perform tw_identity.workflow_require_advanced_routes();end if;
 if w.guidance_definition is not null then perform tw_identity.workflow_require_guidance();end if;
 select count(*) into optional_count from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft','submitted');
 ready:=tw_identity.workflow_step_ready(v.id,s.id) and greatest(v.revision,s.revision)<2147483647;
 if ready and not exists(select 1 from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and kind='additional' and not required and state in ('awaiting_submission','draft') and revision>=2147483647) then
  for r in select rr.* from tw_identity.workflow_routes rr
   where rr.org_id=v.org_id and rr.group_id=v.group_id and rr.version=v.version and rr.step_id=s.step_id
   order by case when w.advanced_conditions is not null then
    (select e.pos from jsonb_array_elements(w.publication_definition->'steps') st
     cross join lateral jsonb_array_elements(st.value->'routes') with ordinality e(value,pos)
     where st.value->>'id'=s.step_id::text and e.value->>'id'=rr.id::text)
   end nulls last,rr.id loop
   if tw_identity.workflow_route_operational(v,s,r,j.applicant_id,role_name) is distinct from true then continue;end if;
   select z.value into rg from jsonb_array_elements(coalesce(w.guidance_definition->'steps','[]'::jsonb)) g cross join lateral jsonb_array_elements(g.value->'routes') z where g.value->>'stepId'=s.step_id::text and z.value->>'routeId'=r.id::text;
   items:=items||jsonb_build_array(jsonb_build_object('routeId',r.id,'kind',r.kind,'targetGroupId',r.target_group_id,'targetVersion',r.target_version,'targetStepId',r.target_step_id,
    'defaultDirections',coalesce(rg->'directions','""'::jsonb),'allowDocuments',coalesce(rg->'allowDocuments','false'::jsonb))
    ||case when r.kind='next_group' then jsonb_build_object('targetGroupName',
      (select name from tw_identity.groups where org_id=v.org_id and id=r.target_group_id))
     else '{}'::jsonb end);

  end loop;
 end if;
 return jsonb_build_object('applicationId',v.application_id,'visitId',v.id,'stepInstanceId',s.id,'visitRevision',v.revision,'stepRevision',s.revision,'ready',ready,'optionalOpen',optional_count,'outcomeDocumentsAvailable',false,'outcomeDirectionsAvailable',exists(select 1 from tw_identity.data_intake_gate where singleton and workflow_outcome_directions_enabled),'routes',items);
end $$;

-- Existing ten-argument transition wrapper calls the same twelve-argument
-- transaction. Preserve its signature and all legacy permission checks.
revoke all on function tw_identity.workflow_require_advanced_routes(),
 tw_identity.workflow_route_matches(tw_identity.workflow_visits,tw_identity.workflow_step_instances,uuid),
 tw_identity.workflow_route_operational(tw_identity.workflow_visits,tw_identity.workflow_step_instances,tw_identity.workflow_routes,uuid,text),
 tw_identity.workflow_transition(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,uuid,boolean,text,text),
 tw_identity.workflow_available_routes(uuid,uuid,uuid,uuid,uuid)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
