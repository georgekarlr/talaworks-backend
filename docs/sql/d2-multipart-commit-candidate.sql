-- Private D2 candidate. Apply after recovery/release; no operational grants.
-- A trusted backend must supply full generation-pinned readback evidence, never
-- a client-provided integrity flag. No provider calls or quota release here.
begin;
alter table tw_identity.data_intake_gate add column multipart_commit_enabled boolean not null default false;
alter table tw_identity.multipart_upload_sessions
 add column canonical_committed_at timestamptz,
 add column canonical_attachment_id uuid unique,
 add column canonical_commit_revision integer,
 add constraint multipart_canonical_commit_shape check(
 (canonical_committed_at is null and canonical_attachment_id is null and canonical_commit_revision is null) or
 (canonical_committed_at is not null and canonical_attachment_id is not null and canonical_commit_revision is not null
 and canonical_commit_revision::bigint=draft_revision::bigint+1 and finished_generation is not null
 and cleanup_key is null and capacity_released_at is null));

-- Allow only the exact atomic ledger-authorized canonical transition. The
-- previous cleanup-release guards remain unchanged. No GUC bypass.
create or replace function tw_identity.guard_multipart_legacy() returns trigger
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;
begin
 if tg_table_name='attachment_transfer_attempts' then
  select * into s from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.reservation_id;
  if s.id is not null then
   if s.canonical_committed_at is null or old.state<>'claimed' or new.state<>'committed'
    or old.attempt_id is distinct from s.transfer_attempt_id or old.draft_revision is distinct from s.draft_revision
    or new.generation is distinct from s.finished_generation or new.stored_at is distinct from s.canonical_committed_at
    or new.committed_at is distinct from s.canonical_committed_at
    or not exists(select 1 from tw_identity.committed_attachments c where c.id=s.canonical_attachment_id and c.reservation_id=old.reservation_id and c.committed_at=s.canonical_committed_at)
    or (to_jsonb(new)-array['state','generation','stored_at','committed_at']) is distinct from (to_jsonb(old)-array['state','generation','stored_at','committed_at'])
    then raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';end if;
  end if;
 elsif tg_table_name='attachment_reservations' then
  select * into s from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.id;
  if new.multipart_cleanup_session_id is distinct from old.multipart_cleanup_session_id or (s.id is not null and new.released_at is distinct from old.released_at) then
   if s.id is null or old.released_at is not null or old.multipart_cleanup_session_id is not null or new.multipart_cleanup_session_id is distinct from s.id
    or s.capacity_released_at is null or s.cleanup_absent_at is null or new.released_at is distinct from s.capacity_released_at
    or new.release_reason is distinct from 'verified_absent' or new.cleanup_key is null
    or (to_jsonb(new)-array['released_at','release_reason','cleanup_key','cleanup_requested_at','multipart_cleanup_session_id']) is distinct from
       (to_jsonb(old)-array['released_at','release_reason','cleanup_key','cleanup_requested_at','multipart_cleanup_session_id'])
    then raise exception 'Multipart cleanup requires dedicated transition' using errcode='42501';end if;
  end if;
 elsif tg_table_name='approval_output_reservations' then
  select * into s from tw_identity.multipart_upload_sessions where output_reservation_id=old.id;
  if s.id is not null and (new.generation is distinct from old.generation or new.committed_at is distinct from old.committed_at or new.attachment_id is distinct from old.attachment_id or new.attempt_id is distinct from old.attempt_id)
   then
   if s.canonical_committed_at is null or old.generation is not null or old.committed_at is not null or old.attachment_id is not null
    or old.attempt_id is distinct from s.transfer_attempt_id or old.claim_revision is distinct from s.draft_revision
    or new.generation is distinct from s.finished_generation or new.committed_at is distinct from s.canonical_committed_at
    or new.attachment_id is distinct from s.canonical_attachment_id
    or (to_jsonb(new)-array['generation','committed_at','attachment_id']) is distinct from (to_jsonb(old)-array['generation','committed_at','attachment_id'])
    then raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';end if;
  end if;
  if new.multipart_cleanup_session_id is distinct from old.multipart_cleanup_session_id or (s.id is not null and new.released_at is distinct from old.released_at) then
   if s.id is null or old.released_at is not null or old.multipart_cleanup_session_id is not null or new.multipart_cleanup_session_id is distinct from s.id
    or s.capacity_released_at is null or s.cleanup_absent_at is null or new.released_at is distinct from s.capacity_released_at or new.cleanup_key is null
    or (to_jsonb(new)-array['released_at','cleanup_key','cleanup_requested_at','multipart_cleanup_session_id']) is distinct from
       (to_jsonb(old)-array['released_at','cleanup_key','cleanup_requested_at','multipart_cleanup_session_id'])
    then raise exception 'Multipart cleanup requires dedicated transition' using errcode='42501';end if;
  end if;
 end if;
 return new;
end $$;

create function tw_identity.multipart_commit_receipt(s tw_identity.multipart_upload_sessions,p_slot uuid) returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('attachmentId',s.canonical_attachment_id,'submissionId',s.submission_id,'slotId',p_slot,
 'revision',s.canonical_commit_revision,'bytes',s.expected_bytes,'mime',s.expected_mime)
 || case when s.output_draft_id is null then '{}'::jsonb else jsonb_build_object('draftId',s.output_draft_id) end
$$;

create function tw_identity.multipart_commit_verified(
 p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,
 p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_generation text,p_bytes bigint,p_sha256 text,p_expires_ms bigint
) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;r tw_identity.attachment_reservations%rowtype;
 o tw_identity.approval_output_reservations%rowtype;t tw_identity.attachment_transfer_attempts%rowtype;
 stamp timestamptz; aid uuid; slot uuid; next_rev integer; replay boolean;
begin
 perform tw_identity.require_multipart_ledger();
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled for share;
 if not found then raise exception 'Multipart commit unavailable' using errcode='42501';end if;
 select * into s from tw_identity.multipart_upload_sessions where id=p_session and actor_id=tw_identity.actor();
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 -- Original request scope and exact evidence must match, including on replay.
 if s.submission_id is distinct from p_submission or s.output_draft_id is distinct from p_draft
 or coalesce(s.applicant_reservation_id,s.output_reservation_id) is distinct from p_res
 or s.case_revision is distinct from p_case_revision or s.draft_revision is distinct from p_revision
 or s.transfer_attempt_id is distinct from p_attempt or s.object_id is distinct from p_object
 or s.destination_id is distinct from p_destination or s.binding_fingerprint is distinct from p_fingerprint or s.binding_mode is distinct from p_mode
 or s.finished_generation is null or s.finished_generation is distinct from p_generation
 or s.expected_bytes is distinct from p_bytes or s.expected_sha256 is distinct from p_sha256
 or floor(extract(epoch from s.expires_at)*1000)::bigint is distinct from p_expires_ms
 or s.expected_bytes>10485760 or s.draft_revision>=2147483647 then raise exception 'Multipart verification mismatch' using errcode='42501';end if;
 replay:=s.canonical_committed_at is not null;
 if replay then
  -- Exact replay while the same resource remains editable at committed revision.
  -- If the draft advanced, expired or was released, the caller must refresh
  -- canonical status instead; never grant historical access through a receipt.
  if s.applicant_reservation_id is not null then
   r:=tw_identity.attachment_transfer_context(p_res,s.canonical_commit_revision);
   select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
   slot:=r.slot_id;
  else
   if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and staff_output_transfers_enabled and staff_output_cleanup_worker_enabled) then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
   o:=tw_identity.output_transfer_context(p_draft,p_res,s.canonical_commit_revision);
   slot:=o.slot_id;
  end if;
  select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
  if s.canonical_committed_at is null or s.cleanup_key is not null or s.capacity_released_at is not null
   or s.expires_at<=clock_timestamp()
   or not coalesce(tw_identity.physical_binding_matches(s.destination_id,s.binding_mode,s.binding_fingerprint),false)
   or not exists(select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m
    where m->>'destinationId'=s.destination_id::text and m->>'mode'=s.binding_mode and m->>'fingerprint'=s.binding_fingerprint)
   then raise exception 'Multipart receipt unavailable' using errcode='42501';end if;
  if s.applicant_reservation_id is not null then
   if r.submission_id is distinct from s.submission_id or r.object_id is distinct from s.object_id or r.destination_id is distinct from s.destination_id
    or t.attempt_id is distinct from s.transfer_attempt_id or t.state<>'committed' or t.generation is distinct from s.finished_generation or t.committed_at is distinct from s.canonical_committed_at
    or not exists(select 1 from tw_identity.committed_attachments c where c.reservation_id=r.id and c.id=s.canonical_attachment_id and c.committed_at=s.canonical_committed_at)
    then raise exception 'Multipart receipt inconsistent' using errcode='40001';end if;
  else
   if o.object_id is distinct from s.object_id or o.destination_id is distinct from s.destination_id or o.attempt_id is distinct from s.transfer_attempt_id or o.generation is distinct from s.finished_generation
    or o.attachment_id is distinct from s.canonical_attachment_id or o.committed_at is distinct from s.canonical_committed_at
    or not exists(select 1 from tw_identity.approval_output_drafts d where d.id=p_draft and d.submission_id=s.submission_id and d.case_revision=s.case_revision)
    then raise exception 'Multipart receipt inconsistent' using errcode='40001';end if;
  end if;
  return tw_identity.multipart_commit_receipt(s,slot);
 end if;
 -- Existing context locks canonical parent/reservation/destination/attempt
 -- before session, rechecks actor, revision, binding, cleanup and expiry.
 s:=tw_identity.multipart_context(p_session);
 if s.submission_id is distinct from p_submission or s.output_draft_id is distinct from p_draft
 or coalesce(s.applicant_reservation_id,s.output_reservation_id) is distinct from p_res
 or s.case_revision is distinct from p_case_revision or s.draft_revision is distinct from p_revision
 or s.transfer_attempt_id is distinct from p_attempt or s.object_id is distinct from p_object or s.destination_id is distinct from p_destination
 or s.binding_fingerprint is distinct from p_fingerprint or s.binding_mode is distinct from p_mode or s.finished_generation is distinct from p_generation
 or s.expected_bytes is distinct from p_bytes or s.expected_sha256 is distinct from p_sha256
 or floor(extract(epoch from s.expires_at)*1000)::bigint is distinct from p_expires_ms
 or s.state<>'finalize_pending' or s.confirmed_parts<>s.part_count or s.canonical_committed_at is not null or s.cleanup_key is not null or s.capacity_released_at is not null
 or exists(select 1 from tw_identity.multipart_upload_parts where session_id=s.id and confirmed_at is null)
 or (select count(*) from tw_identity.multipart_upload_parts where session_id=s.id and confirmed_at is not null)<>s.part_count
 then raise exception 'Multipart commit state changed' using errcode='40001';end if;
 stamp:=clock_timestamp();aid:=gen_random_uuid();next_rev:=s.draft_revision+1;
 if stamp>=s.expires_at then raise exception 'Multipart expired' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set canonical_committed_at=stamp,canonical_attachment_id=aid,canonical_commit_revision=next_rev where id=s.id returning * into s;
 if s.applicant_reservation_id is not null then
  select * into strict r from tw_identity.attachment_reservations where id=s.applicant_reservation_id;
  slot:=r.slot_id;
  insert into tw_identity.committed_attachments(id,reservation_id,committed_at) values(aid,r.id,stamp);
  update tw_identity.attachment_transfer_attempts set state='committed',generation=p_generation,stored_at=stamp,committed_at=stamp where reservation_id=r.id and attempt_id=p_attempt and state='claimed';
  if not found then raise exception 'Multipart claim changed' using errcode='40001';end if;
  update tw_identity.data_submissions set revision=next_rev,updated_at=now() where id=s.submission_id and revision=s.draft_revision;
  if not found then raise exception 'Multipart revision changed' using errcode='40001';end if;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(s.actor_id,r.org_id,'attachment_committed',s.submission_id);
 else
  update tw_identity.approval_output_reservations set generation=p_generation,committed_at=stamp,attachment_id=aid
   where id=s.output_reservation_id and attempt_id=p_attempt and generation is null and committed_at is null returning * into o;
  if not found then raise exception 'Multipart output claim changed' using errcode='40001';end if;
  slot:=o.slot_id;
  update tw_identity.approval_output_drafts set revision=next_rev where id=s.output_draft_id and revision=s.draft_revision;
  if not found then raise exception 'Multipart revision changed' using errcode='40001';end if;
 end if;
 return tw_identity.multipart_commit_receipt(s,slot);
end $$;
revoke all on function tw_identity.multipart_commit_receipt(tw_identity.multipart_upload_sessions,uuid),
 tw_identity.multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
