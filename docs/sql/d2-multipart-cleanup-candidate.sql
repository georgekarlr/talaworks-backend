-- Private multipart cleanup foundation. No grants, live activation or capacity
-- release. Only a quiescent acknowledged session can authorize one removal.
begin;
alter table tw_identity.multipart_upload_sessions
 add column cleanup_key uuid unique,
 add column cleanup_kind text check(cleanup_kind in ('cancel','delete')),
 add column cleanup_started_at timestamptz,
 add column cleanup_absent_at timestamptz,
 add constraint multipart_cleanup_state check(
 (cleanup_key is null and cleanup_kind is null and cleanup_started_at is null and cleanup_absent_at is null)
 or (cleanup_key is not null and cleanup_kind is not null and cleanup_started_at is not null and provider_file_id is not null and
 ((cleanup_kind='cancel' and state='uploading' and finished_generation is null) or
  (cleanup_kind='delete' and state='finalize_pending' and finished_generation=provider_file_id))));

-- Existing canonical lock order remains unchanged. Recheck freeze after
-- acquiring session row lock, before returning any writable context.
create or replace function tw_identity.multipart_context(p_session uuid) returns tw_identity.multipart_upload_sessions
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;r tw_identity.attachment_reservations%rowtype;
 o tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;t tw_identity.attachment_transfer_attempts%rowtype;
begin
 perform tw_identity.require_multipart_ledger();
 select * into s from tw_identity.multipart_upload_sessions where id=p_session and actor_id=tw_identity.actor();
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 if s.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(s.applicant_reservation_id,s.draft_revision);
  select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if not found or t.attempt_id is distinct from s.transfer_attempt_id or t.draft_revision<>s.draft_revision or t.state<>'claimed'
   or r.submission_id<>s.submission_id or r.destination_id<>s.destination_id or r.object_id<>s.object_id
   or r.expected_bytes<>s.expected_bytes or r.expected_sha256<>s.expected_sha256 or r.expected_mime<>s.expected_mime or r.expires_at<>s.expires_at then raise exception 'Multipart scope changed' using errcode='40001';end if;
 else
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and staff_output_transfers_enabled and staff_output_cleanup_worker_enabled) then raise exception 'Staff multipart unavailable' using errcode='42501';end if;
  o:=tw_identity.output_transfer_context(s.output_draft_id,s.output_reservation_id,s.draft_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=s.output_draft_id;
  if d.submission_id<>s.submission_id or d.case_revision<>s.case_revision or o.attempt_id is distinct from s.transfer_attempt_id or o.claim_revision is distinct from s.draft_revision or o.generation is not null
   or o.destination_id<>s.destination_id or o.object_id<>s.object_id or o.expected_bytes<>s.expected_bytes or o.expected_sha256<>s.expected_sha256 or o.expected_mime<>s.expected_mime or o.expires_at<>s.expires_at then raise exception 'Multipart scope changed' using errcode='40001';end if;
 end if;
 if not tw_identity.physical_binding_matches(s.destination_id,s.binding_mode,s.binding_fingerprint) or not exists(
  select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m
  where m->>'destinationId'=s.destination_id::text and m->>'mode'=s.binding_mode and m->>'fingerprint'=s.binding_fingerprint
 ) then raise exception 'Multipart binding changed' using errcode='42501';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.cleanup_key is not null then raise exception 'Multipart frozen for cleanup' using errcode='40001';end if;
 if s.expires_at<=clock_timestamp() then raise exception 'Multipart expired' using errcode='40001';end if;
 return s;
end $$;

create function tw_identity.multipart_cleanup_projection(s tw_identity.multipart_upload_sessions,p_action text) returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('action',p_action,'cleanupKey',s.cleanup_key,'cleanupKind',s.cleanup_kind,
 'providerId',s.provider_file_id,'transferAttemptId',s.transfer_attempt_id,'mode',s.binding_mode,'fingerprint',s.binding_fingerprint,
 'target',jsonb_build_object('sessionId',s.id,'objectId',s.object_id,'destinationId',s.destination_id,'bytes',s.expected_bytes,
 'partBytes',s.part_bytes,'partCount',s.part_count,'sha256',s.expected_sha256,'expiresAt',floor(extract(epoch from s.expires_at)*1000)::bigint))
$$;
-- Independent of actor, intake and new multipart admission. Still owner-only;
-- future wrapper must authenticate dedicated restricted cleanup TLS login.
create function tw_identity.multipart_cleanup_context(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns tw_identity.multipart_upload_sessions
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
   where r.id=s.applicant_reservation_id and r.object_id=s.object_id and r.destination_id=s.destination_id and r.released_at is null
   and t.attempt_id=s.transfer_attempt_id and t.state='claimed'
   and (r.cleanup_requested_at is not null or s.expires_at<=clock_timestamp())) then raise exception 'Multipart cleanup not requested or expired' using errcode='42501';end if;
 else
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_cleanup_worker_enabled) then raise exception 'Output cleanup unavailable' using errcode='42501';end if;
  if not exists(select 1 from tw_identity.approval_output_reservations r where r.id=s.output_reservation_id and r.object_id=s.object_id and r.destination_id=s.destination_id and r.attempt_id=s.transfer_attempt_id
   and r.released_at is null and r.committed_at is null and (r.cleanup_requested_at is not null or s.expires_at<=clock_timestamp())) then raise exception 'Multipart cleanup not requested or expired' using errcode='42501';end if;
 end if;
 return s;
end $$;
create function tw_identity.multipart_begin_cleanup(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;k text;
begin
 s:=tw_identity.multipart_cleanup_context(p_session,p_destination,p_fingerprint,p_mode);
 if s.cleanup_key is not null then
  return tw_identity.multipart_cleanup_projection(s,case when s.cleanup_absent_at is not null then 'confirmed' else 'verify_absence' end);
 end if;
 -- Neither expiry nor missing provider data proves that a prior write has
 -- stopped. Unacknowledged start, part or finish stays charged and untouched.
 if s.provider_file_id is null or exists(select 1 from tw_identity.multipart_upload_parts where session_id=s.id and confirmed_at is null)
 or (s.state='finalize_pending' and s.finished_generation is null) then
  return tw_identity.multipart_cleanup_projection(s,'recovery_required');
 end if;
 k:=case when s.state='uploading' then 'cancel' when s.state='finalize_pending' and s.finished_generation=s.provider_file_id then 'delete' end;
 if k is null then raise exception 'Multipart cleanup state unavailable' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set cleanup_key=gen_random_uuid(),cleanup_kind=k,cleanup_started_at=clock_timestamp() where id=s.id returning * into s;
 return tw_identity.multipart_cleanup_projection(s,k);
end $$;
-- Only records verified provider absence, never releases the original charge.
-- The next atomic capacity transition must use this exact evidence.
create function tw_identity.multipart_record_cleanup_absent(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;
begin
 s:=tw_identity.multipart_cleanup_context(p_session,p_destination,p_fingerprint,p_mode);
 if s.cleanup_key is null or s.cleanup_key is distinct from p_key or s.transfer_attempt_id is distinct from p_attempt or s.object_id is distinct from p_object
 or s.provider_file_id is distinct from p_provider or s.cleanup_kind is distinct from p_kind then raise exception 'Multipart cleanup evidence mismatch' using errcode='42501';end if;
 if s.cleanup_absent_at is null then
  update tw_identity.multipart_upload_sessions set cleanup_absent_at=clock_timestamp() where id=s.id returning * into s;
 end if;
 return tw_identity.multipart_cleanup_projection(s,'confirmed');
end $$;
revoke all on function tw_identity.multipart_cleanup_projection(tw_identity.multipart_upload_sessions,text),tw_identity.multipart_cleanup_context(uuid,uuid,text,text),tw_identity.multipart_begin_cleanup(uuid,uuid,text,text),tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
commit;
