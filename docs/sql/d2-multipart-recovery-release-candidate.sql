-- Owner-private candidate: positive provider recovery and atomic capacity release.
-- No operational grants, no runtime activation, no fabricated storage generation.
begin;
alter table tw_identity.multipart_upload_sessions
 add column capacity_released_at timestamptz,
 add column capacity_release_revision integer check(capacity_release_revision>0),
 add constraint multipart_capacity_release_state check(
 (capacity_released_at is null and capacity_release_revision is null) or
 (capacity_released_at is not null and capacity_release_revision is not null and cleanup_absent_at is not null));
alter table tw_identity.attachment_reservations add column multipart_cleanup_session_id uuid unique references tw_identity.multipart_upload_sessions(id);
alter table tw_identity.approval_output_reservations
 add column multipart_cleanup_session_id uuid unique references tw_identity.multipart_upload_sessions(id),
 drop constraint output_cleanup_state,
 add constraint output_cleanup_state check(
 (cleanup_key is null)=(cleanup_requested_at is null) and
 (cleanup_key is null or attempt_id is not null) and
 (released_at is null or attempt_id is null or (cleanup_key is not null and (generation is not null or multipart_cleanup_session_id is not null)))),
 add constraint output_multipart_release_shape check(multipart_cleanup_session_id is null or
 (released_at is not null and cleanup_key is not null and attempt_id is not null and generation is null and committed_at is null and attachment_id is null));
alter table tw_identity.attachment_reservations add constraint applicant_multipart_release_shape check(multipart_cleanup_session_id is null or
 (released_at is not null and release_reason='verified_absent' and cleanup_key is not null));

-- Confirmed release can be read again after a lost response. No new mutation.
create or replace function tw_identity.multipart_cleanup_context(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns tw_identity.multipart_upload_sessions
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_cleanup_enabled and attachment_cleanup_enabled
 and ((p_mode='byos' and byos_cleanup_worker_enabled) or (p_mode='talaworks_managed' and managed_cleanup_worker_enabled)) for share;
 if not found then raise exception 'Multipart cleanup unavailable' using errcode='42501';end if;
 -- Only session lock; no canonical row updates. Avoid reversing upload lock
 -- order. Existing legacy guards forbid canonical release during this phase.
 select * into s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if not found or s.destination_id is distinct from p_destination or s.binding_fingerprint is distinct from p_fingerprint or s.binding_mode is distinct from p_mode
 or not coalesce(tw_identity.physical_binding_matches(p_destination,p_mode,p_fingerprint),false) then raise exception 'Multipart cleanup binding mismatch' using errcode='42501';end if;
 if s.applicant_reservation_id is not null then
  if not exists(select 1 from tw_identity.attachment_reservations r join tw_identity.attachment_transfer_attempts t on t.reservation_id=r.id
   where r.id=s.applicant_reservation_id and r.object_id=s.object_id and r.destination_id=s.destination_id and ((r.released_at is null and s.capacity_released_at is null) or (r.released_at=s.capacity_released_at and r.multipart_cleanup_session_id=s.id))
   and t.attempt_id=s.transfer_attempt_id and t.state='claimed'
   and (r.cleanup_requested_at is not null or s.expires_at<=clock_timestamp())) then raise exception 'Multipart cleanup not requested or expired' using errcode='42501';end if;
 else
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_cleanup_worker_enabled) then raise exception 'Output cleanup unavailable' using errcode='42501';end if;
  if not exists(select 1 from tw_identity.approval_output_reservations r where r.id=s.output_reservation_id and r.object_id=s.object_id and r.destination_id=s.destination_id and r.attempt_id=s.transfer_attempt_id
   and ((r.released_at is null and s.capacity_released_at is null) or (r.released_at=s.capacity_released_at and r.multipart_cleanup_session_id=s.id)) and r.committed_at is null and (r.cleanup_requested_at is not null or s.expires_at<=clock_timestamp())) then raise exception 'Multipart cleanup not requested or expired' using errcode='42501';end if;
 end if;
 return s;
end $$;

-- Durable positive recovery. No mutation permission, no empty-list inference.
-- Reuse cleanup context so revoked/expired actors need not authenticate.
create function tw_identity.multipart_recovery_target(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;k text;intent jsonb;
begin
 s:=tw_identity.multipart_cleanup_context(p_session,p_destination,p_fingerprint,p_mode);
 if s.cleanup_key is not null then raise exception 'Already frozen for cleanup' using errcode='40001';end if;
 select * into p from tw_identity.multipart_upload_parts where session_id=s.id and confirmed_at is null;
 if s.provider_file_id is null and s.state='start_pending' then k:='start';
 elsif p.part_attempt_id is not null and s.state='uploading' then
  k:='part';intent:=jsonb_build_object('partNumber',p.part_number,'offset',p.byte_offset,'bytes',p.byte_length,'sha1',p.sha1,'sha256',p.sha256);
 elsif s.state='finalize_pending' and s.finished_generation is null then k:='finish';
 else k:='none';end if;
 return jsonb_build_object('kind',k,'work',tw_identity.multipart_cleanup_projection(s,'recovery_required'),
 'partAttemptId',p.part_attempt_id,'intent',intent);
end $$;
create function tw_identity.multipart_record_recovered(p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;
begin
 s:=tw_identity.multipart_cleanup_context(p_session,p_destination,p_fingerprint,p_mode);
 if s.cleanup_key is not null then raise exception 'Already frozen for cleanup' using errcode='40001';end if;
 -- Exact existing marker accepts only matching positive evidence; no new intent.
 return tw_identity.multipart_record_evidence(p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256);
end $$;

-- Allow only a narrowly shaped canonical release tied to a durable, exact
-- terminal ledger marker. No session-setting bypass; ordinary legacy updates
-- still cannot consume a multipart reservation.
create or replace function tw_identity.guard_multipart_legacy() returns trigger
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;
begin
 if tg_table_name='attachment_transfer_attempts' then
  if exists(select 1 from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.reservation_id) then
   raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';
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
   then raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';end if;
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

create function tw_identity.multipart_release_receipt(s tw_identity.multipart_upload_sessions) returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('sessionId',s.id,'released',true,'bytes',s.expected_bytes,'revision',s.capacity_release_revision)
$$;
create function tw_identity.multipart_release_capacity(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;r tw_identity.attachment_reservations%rowtype;
 o tw_identity.approval_output_reservations%rowtype;d tw_identity.data_submissions%rowtype;od tw_identity.approval_output_drafts%rowtype;
 t tw_identity.attachment_transfer_attempts%rowtype;next_revision integer;stamp timestamptz;
begin
 perform 1 from tw_identity.data_intake_gate where singleton and multipart_cleanup_enabled and attachment_cleanup_enabled and
 ((p_mode='byos' and byos_cleanup_worker_enabled) or (p_mode='talaworks_managed' and managed_cleanup_worker_enabled)) for share;
 if not found then raise exception 'Multipart cleanup unavailable' using errcode='42501';end if;
 select * into s from tw_identity.multipart_upload_sessions where id=p_session;
 if not found or s.destination_id is distinct from p_destination or s.binding_fingerprint is distinct from p_fingerprint or s.binding_mode is distinct from p_mode
 or not coalesce(tw_identity.physical_binding_matches(p_destination,p_mode,p_fingerprint),false) then raise exception 'Multipart binding mismatch' using errcode='42501';end if;
 if s.output_reservation_id is not null and not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_cleanup_worker_enabled) then raise exception 'Output cleanup unavailable' using errcode='42501';end if;
 -- Lock parent, reservation and destination in the existing lifecycle order.
 -- Never acquire session lock before parent locks in the release transaction.
 if s.applicant_reservation_id is not null then
  select * into strict r from tw_identity.attachment_reservations where id=s.applicant_reservation_id;
  perform 1 from tw_identity.organizations where id=r.org_id for update;
  perform 1 from tw_identity.groups where id=r.group_id and org_id=r.org_id for update;
  select * into strict d from tw_identity.data_submissions where id=r.submission_id for update;
  perform 1 from tw_identity.attachment_destinations where id=r.destination_id for update;
  select * into strict r from tw_identity.attachment_reservations where id=s.applicant_reservation_id for update;
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
 else
  -- For replay after later output release, lock parent rows without requiring
  -- an editable output draft; first-time transition rejects immutable releases.
  select * into strict od from tw_identity.approval_output_drafts where id=s.output_draft_id;
  select * into strict d from tw_identity.data_submissions where id=od.submission_id;
  perform 1 from tw_identity.organizations where id=d.org_id for update;
  perform 1 from tw_identity.groups where id=d.group_id and org_id=d.org_id for update;
  select * into strict d from tw_identity.data_submissions where id=od.submission_id for update;
  select * into strict od from tw_identity.approval_output_drafts where id=s.output_draft_id for update;
  select * into strict o from tw_identity.approval_output_reservations where id=s.output_reservation_id for update;
  perform 1 from tw_identity.attachment_destinations where id=o.destination_id for update;
 end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.cleanup_absent_at is null or s.cleanup_key is null or s.cleanup_key is distinct from p_key or s.transfer_attempt_id is distinct from p_attempt or s.object_id is distinct from p_object
 or s.destination_id is distinct from p_destination or s.binding_fingerprint is distinct from p_fingerprint or s.binding_mode is distinct from p_mode or s.provider_file_id is distinct from p_provider or s.cleanup_kind is distinct from p_kind
 or not coalesce(tw_identity.physical_binding_matches(p_destination,p_mode,p_fingerprint),false) then raise exception 'Multipart absence evidence mismatch' using errcode='42501';end if;
 if s.capacity_released_at is not null then
  if (s.applicant_reservation_id is not null and (r.multipart_cleanup_session_id is distinct from s.id or r.released_at is distinct from s.capacity_released_at))
   or (s.output_reservation_id is not null and (o.multipart_cleanup_session_id is distinct from s.id or o.released_at is distinct from s.capacity_released_at)) then raise exception 'Multipart release inconsistency' using errcode='40001';end if;
  return tw_identity.multipart_release_receipt(s);
 end if;
 if exists(select 1 from tw_identity.multipart_upload_parts where session_id=s.id and confirmed_at is null) then raise exception 'Unresolved multipart part' using errcode='40001';end if;
 if s.applicant_reservation_id is not null then
  if d.id is distinct from s.submission_id or d.status<>'draft' or d.revision>=2147483647 or r.submission_id is distinct from s.submission_id or r.destination_id is distinct from s.destination_id
   or r.object_id is distinct from s.object_id or r.expected_bytes is distinct from s.expected_bytes or r.expected_sha256 is distinct from s.expected_sha256 or r.expected_mime is distinct from s.expected_mime or r.expires_at is distinct from s.expires_at
   or t.attempt_id is distinct from s.transfer_attempt_id or t.state<>'claimed' or t.generation is not null or r.released_at is not null or r.multipart_cleanup_session_id is not null
   or (r.cleanup_requested_at is null and s.expires_at>clock_timestamp()) or exists(select 1 from tw_identity.committed_attachments where reservation_id=r.id) then raise exception 'Applicant multipart scope changed' using errcode='42501';end if;
  next_revision:=d.revision+1;
 else
  if od.submission_id is distinct from s.submission_id or od.revision>=2147483647 or o.draft_id is distinct from s.output_draft_id or o.destination_id is distinct from s.destination_id
   or o.object_id is distinct from s.object_id or o.expected_bytes is distinct from s.expected_bytes or o.expected_sha256 is distinct from s.expected_sha256 or o.expected_mime is distinct from s.expected_mime or o.expires_at is distinct from s.expires_at
   or o.attempt_id is distinct from s.transfer_attempt_id or o.generation is not null or o.committed_at is not null or o.attachment_id is not null or o.released_at is not null or o.multipart_cleanup_session_id is not null
   or (o.cleanup_requested_at is null and s.expires_at>clock_timestamp()) or exists(select 1 from tw_identity.approval_output_releases where draft_id=od.id) then raise exception 'Staff multipart scope changed' using errcode='42501';end if;
  next_revision:=od.revision+1;
 end if;
 stamp:=clock_timestamp();
 update tw_identity.multipart_upload_sessions set capacity_released_at=stamp,capacity_release_revision=next_revision where id=s.id returning * into s;
 if s.applicant_reservation_id is not null then
  update tw_identity.attachment_reservations set released_at=stamp,release_reason='verified_absent',cleanup_key=coalesce(cleanup_key,gen_random_uuid()),cleanup_requested_at=coalesce(cleanup_requested_at,stamp),multipart_cleanup_session_id=s.id where id=r.id;
  update tw_identity.data_submissions set revision=next_revision,updated_at=now() where id=d.id;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(r.applicant_id,r.org_id,'attachment_cleanup_completed',d.id);
 else
  update tw_identity.approval_output_reservations set released_at=stamp,cleanup_key=coalesce(cleanup_key,gen_random_uuid()),cleanup_requested_at=coalesce(cleanup_requested_at,stamp),multipart_cleanup_session_id=s.id where id=o.id;
  update tw_identity.approval_output_drafts set revision=next_revision where id=od.id;
 end if;
 return tw_identity.multipart_release_receipt(s);
end $$;
revoke all on function tw_identity.multipart_recovery_target(uuid,uuid,text,text),tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),tw_identity.multipart_release_receipt(tw_identity.multipart_upload_sessions),tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
