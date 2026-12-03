-- D2.17: staged endpoint bridge, no operational grants.
begin;
create function tw_identity.service_output_command(p_submission uuid,p_command jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare before_state jsonb; after_state jsonb; d uuid; k text;
begin
 before_state:=tw_identity.staff_output_status(p_submission);
 if p_command is null or jsonb_typeof(p_command)<>'object' then raise exception 'Invalid output command' using errcode='22023';end if;
 k:=p_command->>'kind';
 if k='create' then
  perform tw_identity.create_output_draft(p_submission,(p_command->>'caseRevision')::integer);
 else
  d:=(p_command->>'draftId')::uuid;
  if d is null or d is distinct from (before_state->>'draftId')::uuid or not exists(select 1 from tw_identity.approval_output_drafts where id=d and submission_id=p_submission) or p_command->'confirm' is distinct from 'true'::jsonb then raise exception 'Invalid output scope or confirmation' using errcode='42501';end if;
  case k
   when 'take_over' then perform tw_identity.take_over_output_draft(d,(p_command->>'caseRevision')::integer,(p_command->>'revision')::integer,true);
   when 'remove' then perform tw_identity.request_output_cleanup(d,(p_command->>'reservationId')::uuid,(p_command->>'revision')::integer);
   when 'approve_release' then perform tw_identity.approve_and_release_output(d,(p_command->>'caseRevision')::integer,(p_command->>'revision')::integer,p_command->>'reason',true);
   else raise exception 'Invalid output command' using errcode='22023';
  end case;
 end if;
 after_state:=tw_identity.staff_output_status(p_submission);
 return after_state;
end $$;
revoke all on function tw_identity.service_output_command(uuid,jsonb) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Legacy approve is not offered until the atomic output transaction has inserted its release row.
create or replace function tw_identity.data_staff_detail(p_org uuid,p_group uuid,p_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); v_role text; r tw_identity.data_submissions%rowtype; v tw_identity.intake_rule_versions%rowtype; st jsonb; allowed text[]:='{}'; g tw_identity.groups%rowtype;
begin
 perform tw_identity.require_data_processing();
 v_role:=tw_identity.data_staff_role(p_org,p_group,a);
 if v_role is null or v_role not in ('Owner','Manager','Processor','Approver','Viewer') then raise exception 'Access denied' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where org_id=p_org and group_id=p_group and id=p_id and status='submitted';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into strict v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group and version=r.rule_version;
 select * into strict g from tw_identity.groups where org_id=p_org and id=p_group;
 st:=tw_identity.data_case_state(p_id);
 if g.status<>'archived' and r.applicant_id<>a then
  if st->>'state'='received' and v_role in ('Owner','Manager','Processor','Approver') then allowed:=array['start_review'];
  elsif st->>'state'='in_review' and v_role in ('Owner','Manager','Approver') then allowed:=array['approve','reject'];
  elsif st->>'state' in ('approved','rejected') and v_role in ('Owner','Manager','Approver') then allowed:=array['close'];end if;
 end if;
 if 'approve'=any(allowed) and exists(select 1 from tw_identity.approval_output_rule_versions x where x.org_id=r.org_id and x.group_id=r.group_id and x.rule_version=r.rule_version and x.policy<>'status_only') and not exists(select 1 from tw_identity.approval_output_releases x where x.submission_id=r.id) then allowed:=array_remove(allowed,'approve');end if;
 return jsonb_build_object('submission',tw_identity.data_submission_projection(r),'groupName',g.name,'metadataFields',v.metadata_fields,'workflow',st,'allowedCommands',to_jsonb(allowed));
end $$;
-- Do not grant until isolated integration validation, including output cleanup worker.
commit;
