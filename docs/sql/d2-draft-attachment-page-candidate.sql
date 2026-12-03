-- Applicant draft page and full-set readiness in one stable database snapshot.
-- Candidate only; independent default-off gate.
begin;
alter table tw_identity.data_intake_gate add column draft_attachment_pages_enabled boolean not null default false;
create function tw_identity.my_attachment_page(p_submission uuid,p_revision integer,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();r tw_identity.data_submissions%rowtype;v tw_identity.attachment_rule_versions%rowtype;summary jsonb;result jsonb;cleanup boolean;
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and draft_attachment_pages_enabled) then raise exception 'Draft pages unavailable' using errcode='42501';end if;
 if p_revision is null or p_revision<1 or p_limit is null or p_limit<1 or p_limit>100 then raise exception 'Invalid page request' using errcode='22023';end if;
 summary:=tw_identity.my_attachment_readiness(p_submission);
 if (summary->>'revision')::integer<>p_revision then raise exception 'Draft revision changed' using errcode='40001';end if;
 select * into strict r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft';
 select * into strict v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 cleanup:=exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled);
 with lookahead as materialized (
  select x.id as reservation_id,x.slot_id,x.expected_bytes,x.expected_mime,x.expires_at,x.cleanup_requested_at,
   t.reservation_id as transfer_id,t.state,c.id as attachment_id
  from tw_identity.attachment_reservations x
  left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id
  left join tw_identity.committed_attachments c on c.reservation_id=x.id
  where x.submission_id=r.id and x.applicant_id=a and x.released_at is null and (p_after is null or x.id>p_after)
  order by x.id limit p_limit+1
 ), visible as (select * from lookahead order by reservation_id limit p_limit)
 select jsonb_build_object('summary',summary,'slots',v.slots,'cleanupAvailable',cleanup,
  'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',x.reservation_id,'slotId',x.slot_id,'bytes',x.expected_bytes,'mime',x.expected_mime,
   'expiresAt',floor(extract(epoch from x.expires_at)*1000)::bigint,
   'status',case when x.cleanup_requested_at is not null then 'removal_pending' when x.attachment_id is not null and x.state='committed' then 'committed' when x.state in ('claimed','stored') then 'unconfirmed' when x.expires_at<=now() then 'expired' else 'reserved' end,
   'attachmentId',case when x.cleanup_requested_at is null and x.state='committed' then x.attachment_id else null end,
   'canRemove',cleanup and x.cleanup_requested_at is null and (x.transfer_id is null or x.state='committed' or (x.state='stored' and x.expires_at<=now()))) order by x.reservation_id) from visible x),'[]'::jsonb),
  'nextCursor',case when (select count(*) from lookahead)>p_limit then (select reservation_id from visible order by reservation_id desc limit 1) else null end)
 into result;
 return result;
end $$;
revoke all on function tw_identity.my_attachment_page(uuid,integer,uuid,integer) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
grant execute on function tw_identity.my_attachment_page(uuid,integer,uuid,integer) to authenticated;
create function public.tw_d2_my_attachment_page(p_submission uuid,p_revision integer,p_after uuid,p_limit integer) returns jsonb
language sql stable security invoker set search_path='' as $$
 select tw_identity.my_attachment_page(p_submission,p_revision,p_after,p_limit)
$$;
revoke all on function public.tw_d2_my_attachment_page(uuid,integer,uuid,integer) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
grant execute on function public.tw_d2_my_attachment_page(uuid,integer,uuid,integer) to authenticated;
commit;
