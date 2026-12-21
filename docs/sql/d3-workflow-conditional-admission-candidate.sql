-- Private, opt-in initial admission for sealed conditional workflows.
-- Apply after workflow attachment reservations. No role grants or activation.
begin;
alter table tw_identity.data_intake_gate
 add column workflow_conditional_admission_enabled boolean not null default false;

alter table tw_identity.data_intake_gate
 add column workflow_conditional_transfers_enabled boolean not null default false;

-- For a new conditional source, require a matching acceptance from the
-- current owner and a selected, active destination with a local outcome.
-- Stop before descending into another group to keep checks bounded.
create function tw_identity.workflow_transfer_problem(r tw_identity.workflow_routes)
returns text language plpgsql security definer set search_path='' as $$
declare target tw_identity.workflow_versions%rowtype;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_conditional_transfers_enabled for share;
 if not found then return 'cross-group-admission-review';end if;
 if not tw_identity.workflow_route_is_accepted(r.org_id,r.group_id,r.version,r.step_id,r.id)
 then return 'cross-group-owner-acceptance-missing';end if;
 select w.* into target from tw_identity.workflow_versions w join tw_identity.workflow_admissions a using(org_id,group_id,version)
 where w.org_id=r.org_id and w.group_id=r.target_group_id and w.version=r.target_version and w.sealed_at is not null;
 if not found then return 'cross-group-admission-missing';end if;
 if not exists(select 1 from tw_identity.groups where org_id=r.org_id and id=r.target_group_id and status='active')
  or exists(select 1 from tw_identity.workflow_routes where org_id=r.org_id and group_id=r.target_group_id and version=r.target_version and kind='next_group')
 then return 'cross-group-destination-unavailable';end if;
 if cardinality(tw_identity.workflow_initial_blockers(target))<>0 then return 'cross-group-destination-unavailable';end if;
 return null;
end $$;
revoke all on function tw_identity.workflow_transfer_problem(tw_identity.workflow_routes)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;

-- Conservative subset: each step needs a fallback and every operand used
-- for routing must be required and unconditional. A submitted value can
-- therefore never be unknown. Additional forms cannot select a route.
create function tw_identity.workflow_initial_blockers(w tw_identity.workflow_versions)
returns text[] language plpgsql security definer set search_path='' as $$
declare reasons text[]:='{}'; step jsonb; cfg jsonb; fields jsonb; route tw_identity.workflow_routes%rowtype; problem text;
begin
 if w.sealed_at is null or w.advanced_conditions is null then return array['version-unavailable'];end if;
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_conditional_admission_enabled
  and workflow_instances_enabled and workflow_advanced_routes_enabled and workflow_transitions_enabled
  and workflow_guidance_enabled and workflow_history_enabled for share;
 if not found then reasons:=array_append(reasons,'lifecycle-unavailable');end if;
 if exists(select 1 from tw_identity.intake_rule_versions where org_id=w.org_id and group_id=w.group_id)
 then reasons:=array_append(reasons,'legacy-intake-present');end if;
 if not exists(select 1 from tw_identity.group_intake_settings where org_id=w.org_id and group_id=w.group_id)
 then reasons:=array_append(reasons,'eligibility-not-configured');end if;
 if w.attachment_destination_id is not null or exists(
  select 1 from tw_identity.workflow_forms f cross join lateral jsonb_array_elements(f.definition->'fields') x
  where (f.org_id,f.group_id,f.version)=(w.org_id,w.group_id,w.version) and x.value->>'type'='attachment')
 then
  if w.attachment_destination_id is null then reasons:=array_append(reasons,'attachment-binding-missing');
  elsif not tw_identity.workflow_files_enabled() then reasons:=array_append(reasons,'attachment-admission-review');
  elsif not tw_identity.runtime_destination_registered(w.attachment_destination_id) then reasons:=array_append(reasons,'attachment-destination-unavailable');
  end if;
 end if;
 for route in select * from tw_identity.workflow_routes where org_id=w.org_id and group_id=w.group_id and version=w.version and kind='next_group' order by id loop
  problem:=tw_identity.workflow_transfer_problem(route);
  if problem is not null and not problem=any(reasons) then reasons:=array_append(reasons,problem);end if;
 end loop;
 if not exists(select 1 from tw_identity.workflow_steps where org_id=w.org_id and group_id=w.group_id and version=w.version and position=1)
 then reasons:=array_append(reasons,'missing-entry-step');end if;
 perform tw_identity.workflow_validate_advanced_publication(w.org_id,w.group_id,w.version,w.advanced_conditions);
 for step in select value from jsonb_array_elements(w.advanced_conditions->'steps') loop
  cfg:=step#>'{primary,conditions}';
  select definition->'fields' into strict fields from tw_identity.workflow_forms
   where org_id=w.org_id and group_id=w.group_id and version=w.version and step_id=(step->>'stepId')::uuid and purpose='primary';
  if jsonb_array_length(cfg->'fallbackRouteIds')=0 or exists(
   select 1 from jsonb_path_query(cfg->'routes','$.**.fieldId') as operands(operand)
   where not exists(select 1 from jsonb_array_elements(fields) f where f.value->'id'=operand and f.value->'required'='true'::jsonb)
    or exists(select 1 from jsonb_array_elements(cfg->'visibility') v where v.value->'fieldId'=operand))
  then reasons:=array_append(reasons,'advanced-admission-review');exit;end if;
 end loop;
 return reasons;
end $$;

-- Keep legacy transfers unchanged. New conditional sources and targets
-- require the transfer gate at preview and again in the transition lock.
create or replace function tw_identity.workflow_transfer_admitted(r tw_identity.workflow_routes)
returns boolean language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from tw_identity.workflow_versions where org_id=r.org_id and group_id=r.group_id and version=r.version and advanced_conditions is not null)
 then return tw_identity.workflow_transfer_problem(r) is null;end if;
 return exists(select 1 from tw_identity.workflow_admissions x join tw_identity.workflow_versions y using(org_id,group_id,version)
  where x.org_id=r.org_id and x.group_id=r.target_group_id and x.version=r.target_version and y.sealed_at is not null
  and y.advanced_conditions is null and y.attachment_destination_id is null
  and (y.guidance_definition is null or exists(select 1 from tw_identity.data_intake_gate where singleton and workflow_guidance_enabled)));
end $$;

-- Both the selection and the new visit must pass the same version checks.
-- Existing in-progress visits remain pinned when new admissions are paused.
create or replace function tw_identity.workflow_guard_advanced_admission() returns trigger
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;
begin
 select * into strict w from tw_identity.workflow_versions
 where (org_id,group_id,version)=(new.org_id,new.group_id,new.version);
 if w.attachment_destination_id is not null and w.advanced_conditions is null then raise exception 'Bound admission unavailable' using errcode='42501';end if;
 if w.advanced_conditions is not null then
  if tg_op<>'INSERT' or cardinality(tw_identity.workflow_initial_blockers(w))<>0
   or not exists(select 1 from tw_identity.groups where org_id=w.org_id and id=w.group_id and status='paused' and owner_id=tw_identity.actor())
   or exists(select 1 from tw_identity.workflow_visits where org_id=w.org_id and group_id=w.group_id)
  then raise exception 'Conditional admission unavailable' using errcode='42501';end if;
 end if;
 return new;
end $$;

create or replace function tw_identity.workflow_guard_visit_version() returns trigger
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;
begin
 select * into w from tw_identity.workflow_versions
 where (org_id,group_id,version)=(new.org_id,new.group_id,new.version) and sealed_at is not null;
 if not found or (w.attachment_destination_id is not null and w.advanced_conditions is null) then raise exception 'Workflow admission unavailable' using errcode='42501';end if;
 if w.advanced_conditions is not null then
  if cardinality(tw_identity.workflow_initial_blockers(w))<>0
   or not exists(select 1 from tw_identity.workflow_admissions where org_id=w.org_id and group_id=w.group_id and version=w.version)
  then raise exception 'Conditional admission unavailable' using errcode='42501';end if;
  if new.visit_number=1 then
   if not exists(select 1 from tw_identity.workflow_applications where id=new.application_id and org_id=w.org_id and applicant_id=tw_identity.actor())
    or tw_identity.native_applicant_eligible(w.org_id,w.group_id) is distinct from true
   then raise exception 'Conditional admission unavailable' using errcode='42501';end if;
  else
   -- The transfer command holds the organization and both group locks. Only
   -- the immediately preceding visit can authorize the new group's entry.
   if not exists(
    select 1 from tw_identity.workflow_visits v join tw_identity.workflow_applications j on j.id=v.application_id
    join tw_identity.workflow_step_instances s on s.visit_id=v.id
    join tw_identity.workflow_routes r on (r.org_id,r.group_id,r.version,r.step_id)=(v.org_id,v.group_id,v.version,s.step_id)
    where v.org_id=new.org_id and v.application_id=new.application_id and v.visit_number=new.visit_number-1 and v.state='transferred'
     and s.state='completed' and s.sequence=(select max(last_step.sequence) from tw_identity.workflow_step_instances last_step where last_step.visit_id=v.id)
     and r.kind='next_group' and r.target_group_id=w.group_id and r.target_version=w.version and j.applicant_id<>tw_identity.actor()
     and tw_identity.workflow_staff_step_allowed(v.org_id,v.group_id,v.version,s.step_id,tw_identity.actor())
     and tw_identity.workflow_route_operational(v,s,r,j.applicant_id,tw_identity.data_staff_role(v.org_id,v.group_id,tw_identity.actor())))
   then raise exception 'Transfer unavailable' using errcode='42501';end if;
  end if;
 end if;
 if w.guidance_definition is not null then perform tw_identity.workflow_require_guidance();end if;
 return new;
end $$;

-- False is a read-only readiness check. True rechecks the owner, version,
-- revision and blockers under the same locks before writing once.
create function tw_identity.workflow_initial_admission(p_org uuid,p_group uuid,p_version integer,p_revision integer,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g tw_identity.groups%rowtype; w tw_identity.workflow_versions%rowtype;
 reasons text[]; selected integer; configured boolean;
begin
 if p_confirm is null or p_revision is null or p_revision<1 or p_version is null or p_version<1
 then raise exception 'Invalid admission request' using errcode='22023';end if;
 perform 1 from tw_identity.data_intake_gate where singleton for share;
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into g from tw_identity.groups where org_id=p_org and id=p_group for update;
 if not found or g.owner_id is distinct from a or tw_identity.data_staff_role(p_org,p_group,a) is distinct from 'Owner'
 then raise exception 'Access denied' using errcode='42501';end if;
 select * into w from tw_identity.workflow_versions where org_id=p_org and group_id=p_group and version=p_version;
 reasons:=tw_identity.workflow_initial_blockers(w);
 select version into selected from tw_identity.workflow_admissions where org_id=p_org and group_id=p_group;
 configured:=coalesce(selected=p_version,false);
 if g.status<>'paused' then reasons:=array_append(reasons,'group-not-paused');end if;
 if selected is not null and not configured then reasons:=array_append(reasons,'version-already-selected');end if;
 if exists(select 1 from tw_identity.workflow_visits where org_id=p_org and group_id=p_group)
 then reasons:=array_append(reasons,'existing-workflow-history');end if;
 if g.revision<>p_revision or g.revision>=2147483646 then reasons:=array_append(reasons,'revision-conflict');end if;
 if p_confirm then
  if cardinality(reasons)<>0 then raise exception 'Initial admission unavailable' using errcode='42501';end if;
  if not configured then
   insert into tw_identity.workflow_admissions(org_id,group_id,version) values(p_org,p_group,p_version);
   update tw_identity.groups set revision=revision+1 where org_id=p_org and id=p_group returning * into g;
   insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'workflow_initial_admission',p_group,g.revision);
   configured:=true;
  end if;
 end if;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'version',p_version,'groupRevision',g.revision,
  'configured',configured,'ready',cardinality(reasons)=0,'blockers',reasons);
end $$;

create function tw_identity.workflow_applicant_admission(p_org uuid,p_group uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype; a uuid:=tw_identity.actor();
begin
 perform tw_identity.workflow_require_lifecycle();
 perform 1 from tw_identity.organizations where id=p_org and status='active' for update;
 if not found then raise exception 'Admission unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group and status='active' for update;
 if not found or tw_identity.native_applicant_eligible(p_org,p_group) is distinct from true
 then raise exception 'Admission unavailable' using errcode='42501';end if;
 select v.* into w from tw_identity.workflow_admissions x join tw_identity.workflow_versions v using(org_id,group_id,version)
 where x.org_id=p_org and x.group_id=p_group;
 if not found or cardinality(tw_identity.workflow_initial_blockers(w))<>0 then raise exception 'Admission unavailable' using errcode='42501';end if;
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'version',w.version,'title',w.title,
  'canStart',not exists(select 1 from tw_identity.workflow_applications j join tw_identity.workflow_visits v on v.application_id=j.id
    where j.org_id=p_org and j.applicant_id=a and v.group_id=p_group));
end $$;

revoke all on function tw_identity.workflow_initial_blockers(tw_identity.workflow_versions),
 tw_identity.workflow_initial_admission(uuid,uuid,integer,integer,boolean),
 tw_identity.workflow_applicant_admission(uuid,uuid),
 tw_identity.workflow_guard_advanced_admission(),tw_identity.workflow_guard_visit_version()
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
