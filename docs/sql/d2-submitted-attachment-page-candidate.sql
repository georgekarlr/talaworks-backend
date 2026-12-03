-- D2 scalable listing candidate. Apply after the mixed-runtime candidate on
-- an isolated database only. No public wrapper, new grant, or runtime activation.
begin;
create function tw_identity.submitted_attachment_page(
 p_submission uuid,p_after uuid,p_limit integer
) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare r tw_identity.data_submissions%rowtype; result jsonb;
begin
 -- Reauthorize even when continuing from a cursor; the cursor is not a grant.
 r:=tw_identity.attachment_read_scope(p_submission);
 if p_limit is null or p_limit<1 or p_limit>100 then
  raise exception 'Invalid page size' using errcode='22023';
 end if;
 -- Use the already exposed opaque attachment ID as an exclusive keyset cursor.
 -- Apply scope/visibility predicates before LIMIT. Never aggregate the full list.
 -- A changed destination or removed attachment may disappear between requests.
 with page_rows as materialized (
  select c.id as attachment_id,x.slot_id,f.value->>'label' as label,
   x.expected_bytes as bytes,x.expected_mime as mime
  from tw_identity.attachment_reservations x
  join tw_identity.committed_attachments c on c.reservation_id=x.id
  join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id and t.state='committed'
  join tw_identity.attachment_rule_versions v on v.org_id=x.org_id and v.group_id=x.group_id and v.rule_version=x.rule_version and v.destination_id=x.destination_id
  join tw_identity.attachment_destinations d on d.id=x.destination_id and d.mode=v.mode and tw_identity.runtime_destination_registered(d.id) and d.enabled and d.verified_at is not null
  cross join lateral jsonb_array_elements(v.slots) f(value)
  where x.submission_id=r.id and x.org_id=r.org_id and x.group_id=r.group_id and x.applicant_id=r.applicant_id
   and x.rule_version=r.rule_version and x.released_at is null and x.cleanup_requested_at is null
   and (f.value->>'slotId')::uuid=x.slot_id
   and (p_after is null or c.id>p_after)
  order by c.id
  limit p_limit+1
 ), visible_rows as (
  select * from page_rows order by attachment_id limit p_limit
 )
 select jsonb_build_object('submissionId',r.id,
  'items',coalesce((select jsonb_agg(jsonb_build_object(
   'attachmentId',a.attachment_id,'slotId',a.slot_id,'label',a.label,'bytes',a.bytes,'mime',a.mime
  ) order by a.attachment_id) from visible_rows a),'[]'::jsonb),
  'nextCursor',case when (select count(*) from page_rows)>p_limit
   then (select attachment_id from visible_rows order by attachment_id desc limit 1)
   else null end)
 into result;
 return result;
end $$;
revoke all on function tw_identity.submitted_attachment_page(uuid,uuid,integer)
 from public,anon,authenticated,tw_attachment_cleanup,tw_attachment_service;
commit;
