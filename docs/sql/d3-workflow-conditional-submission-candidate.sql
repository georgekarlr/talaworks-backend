-- Private D3.5 conditional submission integration. Advanced admission remains
-- categorically blocked. No runtime grants or activation.
begin;
alter table tw_identity.workflow_submission_units add column submitted_visibility jsonb,
 add constraint workflow_submitted_visibility_shape check(submitted_visibility is null or
 (state in ('submitted','accepted') and jsonb_typeof(submitted_visibility)='object'
 and octet_length(submitted_visibility::text)<=131072
 and tw_identity.workflow_exact_keys(submitted_visibility,array['hiddenFieldIds','visibleFieldIds'])
 and jsonb_typeof(submitted_visibility->'hiddenFieldIds')='array'
 and jsonb_typeof(submitted_visibility->'visibleFieldIds')='array'));

-- Internal lookup from an authorized canonical row. NULL means a sealed
-- legacy version, not missing advanced configuration.
create function tw_identity.workflow_unit_condition_context(u tw_identity.workflow_submission_units) returns jsonb
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;f tw_identity.workflow_forms%rowtype;step_def jsonb;step_cfg jsonb;template_cfg jsonb;route_ids jsonb:='[]';
begin
 select * into w from tw_identity.workflow_versions where (org_id,group_id,version)=(u.org_id,u.group_id,u.version) and sealed_at is not null;
 if not found then raise exception 'Unsealed workflow version' using errcode='42501';end if;
 if w.advanced_conditions is null then return null;end if;
 select * into f from tw_identity.workflow_forms where (org_id,group_id,version,step_id,id,purpose)=(u.org_id,u.group_id,u.version,u.step_id,u.form_id,u.kind);
 if not found then raise exception 'Conditional template unavailable' using errcode='42501';end if;
 select e.value into step_def from jsonb_array_elements(w.publication_definition->'steps') e where e.value->>'id'=u.step_id::text;
 if not found then raise exception 'Conditional step unavailable' using errcode='42501';end if;
 select e.value into step_cfg from jsonb_array_elements(w.advanced_conditions->'steps') e where e.value->>'stepId'=u.step_id::text;
 if not found then raise exception 'Conditional step configuration unavailable' using errcode='42501';end if;
 if u.kind='primary' then
  template_cfg:=step_cfg->'primary';
  if step_def->'primary'->>'id' is distinct from u.form_id::text then raise exception 'Primary template mismatch' using errcode='42501';end if;
  select coalesce(jsonb_agg(e.value->'id' order by e.pos),'[]'::jsonb) into route_ids from jsonb_array_elements(step_def->'routes') with ordinality e(value,pos);
 elsif u.kind='additional' then
  select e.value into template_cfg from jsonb_array_elements(step_cfg->'additional') e where e.value->>'templateId'=u.form_id::text;
  if not found then raise exception 'Additional conditions unavailable' using errcode='42501';end if;
 else raise exception 'Conditional template purpose unavailable' using errcode='42501';end if;
 if template_cfg->>'templateId' is distinct from u.form_id::text or jsonb_typeof(template_cfg->'conditions') is distinct from 'object' then raise exception 'Conditional template mismatch' using errcode='42501';end if;
 return jsonb_build_object('form',f.definition,'conditions',template_cfg->'conditions','routeIds',route_ids);
end $$;

create function tw_identity.workflow_unit_visibility(u tw_identity.workflow_submission_units,p_answers jsonb,p_complete boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c jsonb;p jsonb;
begin
 c:=tw_identity.workflow_unit_condition_context(u);
 if c is null then return null;end if;
 p:=tw_identity.workflow_validate_conditional_answers(c->'form',c->'conditions',c->'routeIds',p_answers,p_complete);
 return jsonb_build_object('visibleFieldIds',p->'visibleFieldIds','hiddenFieldIds',p->'hiddenFieldIds');
end $$;

create or replace function tw_identity.workflow_save_submission(p_org uuid,p_group uuid,p_application uuid,p_visit uuid,p_step uuid,p_unit uuid,p_visit_revision integer,p_unit_revision integer,p_answers jsonb,p_submit boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;f tw_identity.workflow_forms%rowtype;visibility jsonb;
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
 visibility:=tw_identity.workflow_unit_visibility(u,p_answers,p_submit);
 if visibility is null then perform tw_identity.workflow_validate_answers(f.definition,p_answers,p_submit);end if;
 update tw_identity.workflow_submission_units set answers=p_answers,submitted_visibility=case when p_submit then visibility else null end,state=case when p_submit then 'submitted' else 'draft' end,submitted_at=case when p_submit then clock_timestamp() else null end,revision=revision+1 where id=u.id returning * into u;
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

create or replace function tw_identity.workflow_guard_child() returns trigger
language plpgsql security definer set search_path='' as $$
declare expected_visibility jsonb;
begin
 if tg_op='UPDATE' then
  if new.visit_id is distinct from old.visit_id or new.id is distinct from old.id or new.org_id is distinct from old.org_id then raise exception 'Workflow scope immutable' using errcode='42501';end if;
  if tg_table_name='workflow_step_instances' and (to_jsonb(new)-array['revision','state']) is distinct from (to_jsonb(old)-array['revision','state']) then raise exception 'Step scope immutable' using errcode='42501';end if;
  if tg_table_name='workflow_submission_units' then
   if (to_jsonb(new)-array['revision','state','answers','submitted_at','submitted_visibility']) is distinct from (to_jsonb(old)-array['revision','state','answers','submitted_at','submitted_visibility']) then raise exception 'Submission scope immutable' using errcode='42501';end if;
   if old.state in ('submitted','accepted','cancelled') and (new.answers is distinct from old.answers or new.submitted_at is distinct from old.submitted_at or new.submitted_visibility is distinct from old.submitted_visibility or (new.state is distinct from old.state and not(old.state='submitted' and new.state='accepted'))) then raise exception 'Submitted snapshot immutable' using errcode='42501';end if;
  end if;
 end if;
 perform tw_identity.workflow_require_visit_mutable(new.visit_id);
 if tg_table_name='workflow_submission_units' then
  if new.state='cancelled' then
   if new.submitted_visibility is not null then raise exception 'Cancelled unit cannot have submitted visibility' using errcode='42501';end if;
  else
   expected_visibility:=tw_identity.workflow_unit_visibility(new::tw_identity.workflow_submission_units,new.answers,new.state in ('submitted','accepted'));
   if new.state in ('submitted','accepted') then
    if new.submitted_visibility is distinct from expected_visibility then raise exception 'Submitted visibility mismatch' using errcode='42501';end if;
   elsif new.submitted_visibility is not null then raise exception 'Draft visibility cannot be sealed' using errcode='42501';end if;
  end if;
 end if;
 return new;
end $$;

create or replace function tw_identity.workflow_route_matches(v tw_identity.workflow_visits,s tw_identity.workflow_step_instances,p_route uuid) returns boolean
language plpgsql security definer set search_path='' as $$
declare w tw_identity.workflow_versions%rowtype;g jsonb;c jsonb;q jsonb;u tw_identity.workflow_submission_units%rowtype;
begin
 if s.visit_id is distinct from v.id or s.org_id is distinct from v.org_id or s.group_id is distinct from v.group_id or s.version is distinct from v.version then return false;end if;
 if not exists(select 1 from tw_identity.workflow_routes where org_id=v.org_id and group_id=v.group_id and version=v.version and step_id=s.step_id and id=p_route) then return false;end if;
 select * into w from tw_identity.workflow_versions where org_id=v.org_id and group_id=v.group_id and version=v.version and sealed_at is not null;
 if not found then return false;end if;
 -- Refuse every advanced route until compound transition integration.
 if w.advanced_conditions is not null then return false;end if;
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

revoke all on function tw_identity.workflow_unit_condition_context(tw_identity.workflow_submission_units),
 tw_identity.workflow_unit_visibility(tw_identity.workflow_submission_units,jsonb,boolean),
 tw_identity.workflow_save_submission(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,jsonb,boolean),
 tw_identity.workflow_guard_child(),tw_identity.workflow_route_matches(tw_identity.workflow_visits,tw_identity.workflow_step_instances,uuid)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
