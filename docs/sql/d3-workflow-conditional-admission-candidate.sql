-- Private, opt-in initial admission for sealed conditional data-only workflows.
-- Apply after workflow attachment reservations. No role grants or activation.
begin;
alter table tw_identity.data_intake_gate
 add column workflow_conditional_admission_enabled boolean not null default false;

-- Conservative subset: each step needs a fallback and every operand used
-- for routing must be required and unconditional. A submitted value can
-- therefore never be unknown. Additional forms cannot select a route.
create function tw_identity.workflow_initial_blockers(w tw_identity.workflow_versions)
returns text[] language plpgsql security definer set search_path='' as $$
declare reasons text[]:='{}'; step jsonb; cfg jsonb; fields jsonb;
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
 then reasons:=array_append(reasons,'attachment-admission-review');end if;
 if exists(select 1 from tw_identity.workflow_routes where org_id=w.org_id and group_id=w.group_id and version=w.version and kind='next_group')
 then reasons:=array_append(reasons,'cross-group-admission-review');end if;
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

-- Both the selection and the new visit must pass the same version checks.
-- Existing in-progress visits remain pinned when new admissions are paused.
create or replace function tw_identity.workflow_guard_advanced_admission() returns trigger
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;
begin
 select * into strict w from tw_identity.workflow_versions
 where (org_id,group_id,version)=(new.org_id,new.group_id,new.version);
 if w.attachment_destination_id is not null then raise exception 'Bound admission unavailable' using errcode='42501';end if;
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
 if not found or w.attachment_destination_id is not null then raise exception 'Workflow admission unavailable' using errcode='42501';end if;
 if w.advanced_conditions is not null then
  if new.visit_number<>1 or cardinality(tw_identity.workflow_initial_blockers(w))<>0
   or not exists(select 1 from tw_identity.workflow_admissions where org_id=w.org_id and group_id=w.group_id and version=w.version)
   or not exists(select 1 from tw_identity.workflow_applications where id=new.application_id and org_id=w.org_id and applicant_id=tw_identity.actor())
   or tw_identity.native_applicant_eligible(w.org_id,w.group_id) is distinct from true
  then raise exception 'Conditional admission unavailable' using errcode='42501';end if;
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
