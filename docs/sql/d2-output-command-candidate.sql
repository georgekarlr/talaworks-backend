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
-- Do not grant until isolated integration validation, including output cleanup worker.
commit;
