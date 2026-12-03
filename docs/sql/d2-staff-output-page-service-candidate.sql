-- Bounded staff management candidate: only narrow wrappers are granted.
begin;
alter table tw_identity.data_intake_gate add column staff_output_pages_enabled boolean not null default false;
create function tw_identity.require_staff_output_runtime() returns void
language plpgsql stable security definer set search_path='' as $$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and approval_output_enabled) then raise exception 'Staff output unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $$;
-- Discovery is first page only; subsequent pages must bind the observed draft revision.
create function tw_identity.service_staff_output_page(p_submission uuid,p_case_revision integer,p_draft_revision integer,p_discover boolean,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare summary jsonb;
begin
 perform tw_identity.require_staff_output_runtime();
 if p_discover is null or (p_discover and (p_after is not null or p_draft_revision is not null)) or (p_after is not null and p_draft_revision is null) then raise exception 'Invalid page request' using errcode='22023';end if;
 if p_discover then
  summary:=tw_identity.staff_output_readiness(p_submission);
  p_draft_revision:=(summary->>'revision')::integer;
 end if;
 return tw_identity.staff_output_page(p_submission,p_case_revision,p_draft_revision,p_after,p_limit);
end $$;
-- Do not invoke the legacy unbounded staff_output_status or service_output_command.
create function tw_identity.service_staff_output_command(p_submission uuid,p_case_revision integer,p_command jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();s tw_identity.data_submissions%rowtype;d tw_identity.approval_output_drafts%rowtype;k text;keys text[];role_name text;expected integer;released boolean;reservation uuid;
begin
 perform tw_identity.require_staff_output_runtime();
 perform tw_identity.require_data_processing();
 if p_case_revision is null or p_case_revision not between 1 and 2147483646 or p_command is null or jsonb_typeof(p_command)<>'object' then raise exception 'Invalid command' using errcode='22023';end if;
 k:=p_command->>'kind';
 select array_agg(x order by x) into keys from jsonb_object_keys(p_command) x;
 if k='create' then
  if keys is distinct from array['caseRevision','kind'] then raise exception 'Invalid command' using errcode='22023';end if;
 elsif k='take_over' then
  if keys is distinct from array['caseRevision','confirm','draftId','kind','revision'] then raise exception 'Invalid command' using errcode='22023';end if;
 elsif k='remove' then
  if keys is distinct from array['confirm','draftId','kind','reservationId','revision'] then raise exception 'Invalid command' using errcode='22023';end if;
 elsif k='approve_release' then
  if keys is distinct from array['caseRevision','confirm','draftId','kind','reason','revision'] or jsonb_typeof(p_command->'reason') is distinct from 'string' or length(btrim(p_command->>'reason')) not between 1 and 1000 then raise exception 'Invalid command' using errcode='22023';end if;
 else raise exception 'Invalid command' using errcode='22023';end if;
 if k<>'remove' and (jsonb_typeof(p_command->'caseRevision') is distinct from 'number' or (p_command->>'caseRevision') !~ '^[1-9][0-9]{0,9}$' or (p_command->>'caseRevision')::numeric<>p_case_revision) then raise exception 'Invalid case revision' using errcode='22023';end if;
 if k<>'create' then
  if p_command->'confirm' is distinct from 'true'::jsonb or jsonb_typeof(p_command->'draftId') is distinct from 'string' or (p_command->>'draftId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or jsonb_typeof(p_command->'revision') is distinct from 'number' or (p_command->>'revision') !~ '^[1-9][0-9]{0,9}$' or (p_command->>'revision')::numeric not between 1 and 2147483646 then raise exception 'Invalid command scope' using errcode='22023';end if;
  expected:=(p_command->>'revision')::integer;
 end if;
 if k='remove' then
  if jsonb_typeof(p_command->'reservationId') is distinct from 'string' or (p_command->>'reservationId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'Invalid reservation' using errcode='22023';end if;
  reservation:=(p_command->>'reservationId')::uuid;
 end if;
 select * into s from tw_identity.data_submissions where id=p_submission and status='submitted';
 if not found or a is null or s.applicant_id=a then raise exception 'Access denied' using errcode='42501';end if;
 -- Match existing lock order; current role and case revision checked after locks.
 perform 1 from tw_identity.organizations where id=s.org_id for update;
 perform 1 from tw_identity.groups where id=s.group_id and org_id=s.org_id for update;
 select * into strict s from tw_identity.data_submissions where id=p_submission and status='submitted' for update;
 role_name:=tw_identity.data_staff_role(s.org_id,s.group_id,a);
 if role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 if s.revision<>p_case_revision then raise exception 'Case revision conflict' using errcode='40001';end if;
 if k='create' then
  perform tw_identity.create_output_draft(s.id,p_case_revision);
 else
  select * into d from tw_identity.approval_output_drafts where id=(p_command->>'draftId')::uuid and submission_id=s.id;
  if not found then raise exception 'Access denied' using errcode='42501';end if;
  case k
   when 'take_over' then perform tw_identity.take_over_output_draft(d.id,p_case_revision,expected,true);
   when 'remove' then perform tw_identity.request_output_cleanup(d.id,reservation,expected);
   when 'approve_release' then perform tw_identity.approve_and_release_output(d.id,p_case_revision,expected,btrim(p_command->>'reason'),true);
  end case;
 end if;
 select * into strict s from tw_identity.data_submissions where id=p_submission;
 select * into strict d from tw_identity.approval_output_drafts where submission_id=s.id;
 released:=exists(select 1 from tw_identity.approval_output_releases where submission_id=s.id);
 return jsonb_build_object('kind',k,'submissionId',s.id,'caseRevision',s.revision,'draftId',d.id,'revision',d.revision,'released',released);
end $$;
revoke all on function tw_identity.require_staff_output_runtime(),tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer),tw_identity.service_staff_output_command(uuid,integer,jsonb) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
grant execute on function tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer),tw_identity.service_staff_output_command(uuid,integer,jsonb) to tw_attachment_service;
commit;
