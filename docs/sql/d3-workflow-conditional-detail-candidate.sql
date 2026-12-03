-- Private D3.5 conditional read projection; no admission, route or grant changes.
begin;
-- Internal helper called ONLY after the existing scoped detail authorization.
-- Legacy responses keep their exact shape. For advanced versions the full
-- sealed form and visibility rules support editing; no route rule exposure.
-- Staff draft visibility is redacted as well as answers because it can reveal
-- the values of hidden answers indirectly.
create function tw_identity.workflow_unit_conditional_projection(u tw_identity.workflow_submission_units,p_access text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c jsonb;visibility jsonb;completed boolean;
begin
 if p_access is null or p_access not in ('applicant','staff') then raise exception 'Invalid access' using errcode='22023';end if;
 c:=tw_identity.workflow_unit_condition_context(u);
 if c is null then return '{}'::jsonb;end if;
 completed:=u.state in ('submitted','accepted');
 if not completed and u.submitted_visibility is not null then raise exception 'Unexpected draft snapshot' using errcode='42501';end if;
 if p_access='staff' and not completed then
  visibility:=null;
 else
  visibility:=tw_identity.workflow_unit_visibility(u,u.answers,completed);
  if visibility is null then raise exception 'Conditional visibility unavailable' using errcode='42501';end if;
  if completed then
   if visibility is distinct from u.submitted_visibility then raise exception 'Submitted visibility mismatch' using errcode='42501';end if;
   visibility:=u.submitted_visibility;
  end if;
 end if;
 return jsonb_build_object('conditional',jsonb_build_object('visibilityRules',c->'conditions'->'visibility','fieldVisibility',visibility));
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
 'requestInstructions',u.request_instructions,'readyToProceed',tw_identity.workflow_step_ready(v.id,s.id)) || tw_identity.workflow_unit_conditional_projection(u,p_access);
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
 'requestInstructions',u.request_instructions,'readyToProceed',v.state='active' and tw_identity.workflow_step_ready(v.id,s.id)) || tw_identity.workflow_unit_conditional_projection(u,p_access);
end $$;

revoke all on function tw_identity.workflow_unit_conditional_projection(tw_identity.workflow_submission_units,text),
 tw_identity.workflow_unit_detail(uuid,uuid,uuid,uuid,uuid,uuid,text),
 tw_identity.workflow_history_unit_detail(uuid,uuid,uuid,uuid,uuid,uuid,text)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
