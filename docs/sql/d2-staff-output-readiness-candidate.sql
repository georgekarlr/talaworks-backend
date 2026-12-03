-- Private staff output readiness summary; no operational grant or activation.
begin;
create function tw_identity.staff_output_readiness(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); s tw_identity.data_submissions%rowtype; v tw_identity.approval_output_rule_versions%rowtype; d tw_identity.approval_output_drafts%rowtype;
 role_name text; result jsonb; ready boolean; is_released boolean; allocation_ok boolean; allowed boolean;
begin
 perform tw_identity.require_data_processing();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and approval_output_enabled) then raise exception 'Output management unavailable' using errcode='42501';end if;
 select * into s from tw_identity.data_submissions where id=p_submission and status='submitted';
 if not found or s.applicant_id=a then raise exception 'Access denied' using errcode='42501';end if;
 role_name:=tw_identity.data_staff_role(s.org_id,s.group_id,a);
 if role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.approval_output_rule_versions where org_id=s.org_id and group_id=s.group_id and rule_version=s.rule_version;
 if not found or v.policy='status_only' then
  return jsonb_build_object('submissionId',s.id,'caseRevision',s.revision,'policy','status_only','draftId',null,'revision',null,'released',false,
   'activeCount',0,'blockingCount',0,'slotCounts','[]'::jsonb,'outputRequirementsMet',false,'canReviewRelease',false);
 end if;
 select * into d from tw_identity.approval_output_drafts where submission_id=s.id;
 is_released:=exists(select 1 from tw_identity.approval_output_releases where submission_id=s.id);
 -- Reuse the same canonical whole-draft predicate as the release transaction.
 ready:=coalesce(tw_identity.output_ready_for_release(d.id,v.slots,v.destination_id),false);
 allocation_ok:=exists(select 1 from tw_identity.attachment_destinations dst where dst.id=v.destination_id and tw_identity.destination_charged_bytes(dst.id)<=dst.quota_bytes);
 allowed:=coalesce(ready and allocation_ok and not is_released and d.case_revision=s.revision and role_name in ('Owner','Manager','Approver')
  and tw_identity.configured_destination_accepts_new_files(v.destination_id)
  and exists(select 1 from tw_identity.groups g where g.org_id=s.org_id and g.id=s.group_id and g.status<>'archived')
  and exists(select 1 from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state='in_review'),false);
 with policies as (
  select (f->>'slotId')::uuid as slot_id,(f->>'maxBytes')::bigint as max_bytes,f->'allowedMimeTypes' as mimes from jsonb_array_elements(v.slots) f
 ), classified as (
  select r.slot_id,coalesce(r.cleanup_key is null and r.committed_at is not null and r.attachment_id is not null and r.generation is not null
   and r.destination_id=v.destination_id and p.slot_id is not null and (p.max_bytes is null or r.expected_bytes<=p.max_bytes) and p.mimes ? r.expected_mime,false) as valid
  from tw_identity.approval_output_reservations r left join policies p on p.slot_id=r.slot_id
  where r.draft_id=d.id and r.released_at is null
 ), counts as (
  select slot_id,count(*) as active_count,count(*) filter(where valid) as committed_count from classified group by slot_id
 ), totals as (
  select count(*) as active_count,count(*) filter(where not valid) as blocking_count from classified
 )
 select jsonb_build_object('submissionId',s.id,'caseRevision',s.revision,'policy',v.policy,'draftId',d.id,'revision',d.revision,'released',is_released,
  'activeCount',totals.active_count,'blockingCount',totals.blocking_count,'outputRequirementsMet',ready,'canReviewRelease',allowed,
  'slotCounts',coalesce((select jsonb_agg(jsonb_build_object('slotId',p.slot_id,'activeCount',coalesce(c.active_count,0),'committedCount',coalesce(c.committed_count,0)) order by p.slot_id)
   from policies p left join counts c on c.slot_id=p.slot_id),'[]'::jsonb))
 into result from totals;
 return result;
end $$;
revoke all on function tw_identity.staff_output_readiness(uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
