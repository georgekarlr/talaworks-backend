-- Bounded applicant attachment summary, private candidate only.
-- Not a submit authorization. Mutations still run the existing locked checks.
begin;
create function tw_identity.my_attachment_readiness(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype;
 result jsonb; allowed boolean; allocation_ok boolean;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 if not found then raise exception 'File rules unavailable' using errcode='42501';end if;
 allowed:=coalesce(tw_identity.runtime_destination_registered(v.destination_id) and r.rule_version=(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id)
 and tw_identity.native_applicant_eligible(r.org_id,r.group_id)
 and exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots)
 and exists(select 1 from tw_identity.attachment_destinations d where d.id=v.destination_id and d.org_id=r.org_id and d.group_id=r.group_id and d.enabled and d.verified_at is not null and d.mode=v.mode),false);
 allocation_ok:=exists(select 1 from tw_identity.attachment_destinations d where d.id=v.destination_id and tw_identity.destination_charged_bytes(d.id)<=d.quota_bytes);
 -- Count across the complete active reservation set, including unresolved rows.
 -- Never use page length or return provider identifiers or full item arrays.
 with policies as (
  select (f->>'slotId')::uuid as slot_id,(f->>'minFiles')::bigint as minimum,
   (f->>'maxFiles')::bigint as maximum,(f->>'maxBytes')::bigint as max_bytes,f->'allowedMimeTypes' as mimes
  from jsonb_array_elements(v.slots) f
 ), classified as (
  select x.slot_id,coalesce(x.cleanup_requested_at is null and t.state='committed' and c.id is not null
   and x.org_id=r.org_id and x.group_id=r.group_id and x.applicant_id=a and x.rule_version=v.rule_version
   and x.destination_id=v.destination_id and p.slot_id is not null
   and (p.max_bytes is null or x.expected_bytes<=p.max_bytes) and p.mimes ? x.expected_mime,false) as valid
  from tw_identity.attachment_reservations x
  left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id
  left join tw_identity.committed_attachments c on c.reservation_id=x.id
  left join policies p on p.slot_id=x.slot_id
  where x.submission_id=r.id and x.released_at is null
 ), counts as (
  select slot_id,count(*) as active_count,count(*) filter(where valid) as committed_count
  from classified group by slot_id
 ), slot_counts as (
  select p.slot_id,p.minimum,p.maximum,coalesce(c.active_count,0) as active_count,coalesce(c.committed_count,0) as committed_count
  from policies p left join counts c on c.slot_id=p.slot_id
 ), totals as (
  select count(*) as active_count,count(*) filter(where not valid) as blocking_count from classified
 )
 select jsonb_build_object('submissionId',r.id,'revision',r.revision,'ruleVersion',r.rule_version,
  'canUpload',allowed,'allocationWithinQuota',allocation_ok,
  'activeCount',totals.active_count,'blockingCount',totals.blocking_count,
  'attachmentRequirementsMet',allowed and allocation_ok and totals.blocking_count=0
    and not exists(select 1 from slot_counts c where c.committed_count<c.minimum or (c.maximum is not null and c.committed_count>c.maximum)),
  'slotCounts',coalesce((select jsonb_agg(jsonb_build_object('slotId',c.slot_id,'activeCount',c.active_count,'committedCount',c.committed_count) order by c.slot_id) from slot_counts c),'[]'::jsonb))
 into result from totals;
 return result;
end $$;
revoke all on function tw_identity.my_attachment_readiness(uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
