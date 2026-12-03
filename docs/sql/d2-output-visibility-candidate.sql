-- D2.16 private read and management contracts. No new operational grants.
begin;
alter table tw_identity.data_intake_gate add column approval_output_downloads_enabled boolean not null default false;
-- Only current canonical actor and owned submission or explicitly granted staff.
-- Released output is independent of future output staging enablement.
create function tw_identity.released_output_scope(p_submission uuid) returns tw_identity.data_submissions
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); s tw_identity.data_submissions%rowtype; role_name text;
begin
 perform tw_identity.require_data_processing();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and approval_output_downloads_enabled and attachment_downloads_enabled) then raise exception 'Output downloads unavailable' using errcode='42501';end if;
 select * into s from tw_identity.data_submissions where id=p_submission and status='submitted';
 if not found or a is null then raise exception 'Access denied' using errcode='42501';end if;
 if s.applicant_id<>a then
  role_name:=tw_identity.data_staff_role(s.org_id,s.group_id,a);
  if role_name is null or role_name not in ('Owner','Manager','Processor','Approver','Viewer') then raise exception 'Access denied' using errcode='42501';end if;
 end if;
 return s;
end $$;
-- Canonical released rows, exact version and scope, approved or closed-approved only.
-- Internal relation is never granted directly; provider identifiers stay server side.
create function tw_identity.released_output_rows(p_submission uuid)
returns table(attachment_id uuid,slot_id uuid,label text,bytes bigint,mime text,destination_id uuid,object_id uuid,generation text,sha256 text)
language sql stable set search_path='' as $$
 select r.attachment_id,r.slot_id,f.value->>'label',r.expected_bytes,r.expected_mime,r.destination_id,r.object_id,r.generation,r.expected_sha256
 from tw_identity.data_submissions s
 join tw_identity.data_case_workflow w on w.submission_id=s.id and w.decision='approved' and w.state in ('approved','closed')
 join tw_identity.approval_output_releases l on l.submission_id=s.id
 join tw_identity.approval_output_drafts d on d.id=l.draft_id and d.submission_id=s.id and d.revision=l.draft_revision and d.case_revision=l.case_revision
 join tw_identity.approval_output_rule_versions v on v.org_id=s.org_id and v.group_id=s.group_id and v.rule_version=s.rule_version and v.policy<>'status_only'
 join tw_identity.approval_output_reservations r on r.draft_id=d.id and r.destination_id=v.destination_id
 join tw_identity.attachment_destinations dst on dst.id=r.destination_id and dst.org_id=s.org_id and dst.group_id=s.group_id
 cross join lateral jsonb_array_elements(v.slots) f(value)
 where s.id=p_submission and s.status='submitted' and s.revision>l.case_revision
 and r.released_at is null and r.cleanup_key is null and r.committed_at is not null and r.attachment_id is not null and r.generation is not null
 and (f.value->>'slotId')::uuid=r.slot_id and r.expected_bytes<=coalesce((f.value->>'maxBytes')::bigint,9223372036854775807::bigint) and f.value->'allowedMimeTypes' ? r.expected_mime
$$;
create function tw_identity.released_output_list(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare s tw_identity.data_submissions%rowtype;
begin
 s:=tw_identity.released_output_scope(p_submission);
 return jsonb_build_object('submissionId',s.id,'items',coalesce((select jsonb_agg(jsonb_build_object('attachmentId',r.attachment_id,'slotId',r.slot_id,'label',r.label,'bytes',r.bytes,'mime',r.mime,'available',tw_identity.runtime_destination_registered(r.destination_id)) order by r.slot_id,r.attachment_id) from tw_identity.released_output_rows(s.id) r),'[]'::jsonb));
end $$;
create function tw_identity.service_output_read_target(p_submission uuid,p_attachment uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare s tw_identity.data_submissions%rowtype;target jsonb;
begin
 s:=tw_identity.released_output_scope(p_submission);
 select jsonb_build_object('submissionId',s.id,'attachmentId',r.attachment_id,'destinationId',r.destination_id,'objectId',r.object_id,'generation',r.generation,'bytes',r.bytes,'sha256',r.sha256,'mime',r.mime) into target
 from tw_identity.released_output_rows(s.id) r where r.attachment_id=p_attachment and tw_identity.runtime_destination_configured(r.destination_id);
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 return target;
end $$;
-- Staff-only management projection. Readiness is advisory; mutations recheck under locks.
create function tw_identity.staff_output_status(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();s tw_identity.data_submissions%rowtype;v tw_identity.approval_output_rule_versions%rowtype;d tw_identity.approval_output_drafts%rowtype;role_name text;st text;active boolean;is_released boolean:=false;available boolean:=false;editable boolean:=false;can_manage boolean:=false;items jsonb:='[]';allowed text[]:='{}';
begin
 perform tw_identity.require_data_processing();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and approval_output_enabled) then raise exception 'Output management unavailable' using errcode='42501';end if;
 select * into s from tw_identity.data_submissions where id=p_submission and status='submitted';
 if not found or a is null or s.applicant_id=a then raise exception 'Access denied' using errcode='42501';end if;
 role_name:=tw_identity.data_staff_role(s.org_id,s.group_id,a);
 if role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.approval_output_rule_versions where org_id=s.org_id and group_id=s.group_id and rule_version=s.rule_version;
 if not found or v.policy='status_only' then return jsonb_build_object('submissionId',s.id,'caseRevision',s.revision,'policy','status_only','draftId',null,'revision',null,'slots','[]'::jsonb,'items','[]'::jsonb,'released',false,'allowedCommands','[]'::jsonb);end if;
 select * into d from tw_identity.approval_output_drafts where submission_id=s.id;
 select state into st from tw_identity.data_case_workflow where submission_id=s.id;
 select status<>'archived' into active from tw_identity.groups where id=s.group_id and org_id=s.org_id;
 available:=coalesce(tw_identity.configured_destination_accepts_new_files(v.destination_id),false);
 is_released:=exists(select 1 from tw_identity.approval_output_releases where submission_id=s.id);
 editable:=coalesce(active and st='in_review' and available and not is_released,false);
 can_manage:=coalesce(not is_released and d.id is not null and (role_name in ('Owner','Manager') or d.author_id=a),false);
 if d.id is null then
  if editable then allowed:=array['create'];end if;
 else
  select coalesce(jsonb_agg(jsonb_build_object('reservationId',r.id,'slotId',r.slot_id,'bytes',r.expected_bytes,'mime',r.expected_mime,'status',case when r.cleanup_key is not null then 'removal_pending' when r.committed_at is not null then 'committed' when r.attempt_id is not null then 'unconfirmed' when r.expires_at<=now() then 'expired' else 'reserved' end,'canRemove',can_manage and r.cleanup_key is null and exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled)) order by r.slot_id,r.id),'[]'::jsonb) into items
  from tw_identity.approval_output_reservations r where r.draft_id=d.id and r.released_at is null;
  if editable and d.author_id=a and d.case_revision=s.revision then allowed:=array_append(allowed,'reserve');end if;
  if editable and role_name in ('Owner','Manager') and not exists(select 1 from tw_identity.approval_output_reservations where draft_id=d.id and released_at is null) then allowed:=array_append(allowed,'take_over');end if;
  if editable and role_name in ('Owner','Manager','Approver') and d.case_revision=s.revision and tw_identity.output_ready_for_release(d.id,v.slots,v.destination_id) and exists(select 1 from tw_identity.attachment_destinations dst where dst.id=v.destination_id and tw_identity.destination_charged_bytes(dst.id)<=dst.quota_bytes) then allowed:=array_append(allowed,'approve_release');end if;
 end if;
 return jsonb_build_object('submissionId',s.id,'caseRevision',s.revision,'policy',v.policy,'draftId',d.id,'revision',d.revision,'slots',v.slots,'items',items,'released',is_released,'allowedCommands',to_jsonb(allowed));
end $$;
revoke all on function tw_identity.released_output_scope(uuid),tw_identity.released_output_rows(uuid),tw_identity.released_output_list(uuid),tw_identity.service_output_read_target(uuid,uuid),tw_identity.staff_output_status(uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- No HTTP routes or direct grants, no activation.
commit;
