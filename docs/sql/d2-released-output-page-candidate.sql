-- Private released document pagination; apply after D2 output command candidate
-- in disposable PostgreSQL only. No new operational grants or HTTP activation.
begin;
create function tw_identity.released_output_page(p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare s tw_identity.data_submissions%rowtype; result jsonb;
begin
 s:=tw_identity.released_output_scope(p_submission);
 if p_limit is null or p_limit<1 or p_limit>100 then
  raise exception 'Invalid page size' using errcode='22023';
 end if;
 -- Use exactly the existing canonical release relation, not draft reservations.
 -- Unavailable destinations remain visible with available=false, as in the old list.
 with page_rows as materialized (
  select r.attachment_id,r.slot_id,r.label,r.bytes,r.mime,r.destination_id
  from tw_identity.released_output_rows(s.id) r
  where p_after is null or r.attachment_id>p_after
  order by r.attachment_id limit p_limit+1
 ), visible_rows as (
  select * from page_rows order by attachment_id limit p_limit
 )
 select jsonb_build_object('submissionId',s.id,
  'items',coalesce((select jsonb_agg(jsonb_build_object(
   'attachmentId',a.attachment_id,'slotId',a.slot_id,'label',a.label,'bytes',a.bytes,'mime',a.mime,
   'available',tw_identity.runtime_destination_registered(a.destination_id)
  ) order by a.attachment_id) from visible_rows a),'[]'::jsonb),
  'nextCursor',case when (select count(*) from page_rows)>p_limit
   then (select attachment_id from visible_rows order by attachment_id desc limit 1) else null end)
 into result;
 return result;
end $$;
revoke all on function tw_identity.released_output_page(uuid,uuid,integer)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
