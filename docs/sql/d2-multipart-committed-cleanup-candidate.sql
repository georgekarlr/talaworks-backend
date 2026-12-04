-- Private committed-generation cleanup candidate. Existing authorized draft
-- removal requests are the only admission; no submitted/official output erasure.
-- No grants, provider calls, scheduled jobs, or runtime activation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled and not multipart_commit_enabled) then raise exception 'D2 committed multipart cleanup requires all twenty-two gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 committed multipart cleanup requires restricted roles and no operational login';end if;
 if exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='multipart_committed_cleanup_enabled') then raise exception 'D2 committed multipart cleanup gate already exists';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger')))<>25 then raise exception 'D2 committed multipart cleanup prerequisite inventory invalid';end if;
 if (select count(*) from pg_proc where oid in ('tw_identity.multipart_cleanup_context(uuid,uuid,text,text)'::regprocedure,'tw_identity.multipart_begin_cleanup(uuid,uuid,text,text)'::regprocedure,'tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,'tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,'tw_identity.attachment_cleanup_target(uuid)'::regprocedure,'tw_identity.bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.guard_multipart_legacy()'::regprocedure,'tw_identity.multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)'::regprocedure) and prosecdef and provolatile='v' and 'search_path=""'=any(proconfig))<>8 then raise exception 'D2 committed multipart cleanup prerequisite functions invalid';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass,'tw_identity.attachment_reservations'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.approval_output_reservations'::regclass) and relrowsecurity)<>5 then raise exception 'D2 committed multipart cleanup requires private tables';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and t.tgtype=19 and t.tgfoid='tw_identity.guard_multipart_legacy()'::regprocedure and ((t.tgname='multipart_legacy_attempt_guard' and t.tgrelid='tw_identity.attachment_transfer_attempts'::regclass) or (t.tgname='multipart_legacy_applicant_guard' and t.tgrelid='tw_identity.attachment_reservations'::regclass) or (t.tgname='multipart_legacy_output_guard' and t.tgrelid='tw_identity.approval_output_reservations'::regclass)))<>3 then raise exception 'D2 committed multipart cleanup legacy guards invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 committed multipart cleanup pending part index invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 committed multipart cleanup reservation size boundary changed';end if;
 if (select count(*) from pg_constraint where conrelid='tw_identity.multipart_upload_sessions'::regclass and convalidated and conname in ('multipart_canonical_commit_shape','multipart_upload_sessions_canonical_attachment_id_key'))<>2 then raise exception 'D2 committed multipart cleanup constraints invalid';end if;
 if not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='multipart_commit_enabled' and is_nullable='NO' and data_type='boolean' and column_default='false') then raise exception 'D2 committed multipart cleanup gate invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 committed multipart cleanup prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 committed multipart cleanup prerequisite cleanup allowlist invalid';end if;
 if not exists(select 1 from pg_constraint where conrelid='tw_identity.approval_output_reservations'::regclass and conname='output_multipart_release_shape' and convalidated) then raise exception 'D2 committed multipart cleanup output release constraint missing';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column multipart_committed_cleanup_enabled boolean not null default false;
alter table tw_identity.multipart_upload_sessions
 drop constraint multipart_canonical_commit_shape,
 add constraint multipart_canonical_commit_shape check(
 (canonical_committed_at is null and canonical_attachment_id is null and canonical_commit_revision is null) or
 (canonical_committed_at is not null and canonical_attachment_id is not null and canonical_commit_revision is not null
 and canonical_commit_revision::bigint=draft_revision::bigint+1 and finished_generation is not null
 and (cleanup_key is null or (cleanup_kind is not null and cleanup_kind='delete' and cleanup_started_at is not null and cleanup_started_at>=canonical_committed_at))
 and (capacity_released_at is null or (cleanup_absent_at is not null and capacity_release_revision is not null and capacity_release_revision>canonical_commit_revision
 and capacity_released_at>=cleanup_absent_at))));
alter table tw_identity.approval_output_reservations
 drop constraint output_multipart_release_shape,
 add constraint output_multipart_release_shape check(multipart_cleanup_session_id is null or
 (released_at is not null and cleanup_key is not null and attempt_id is not null and
 ((generation is null and committed_at is null and attachment_id is null) or
  (generation is not null and committed_at is not null and attachment_id is not null))));

-- Existing legacy wrappers must never obtain a deletion target for multipart.
-- Existing completion guards continue to reject independent capacity release.
create or replace function tw_identity.attachment_cleanup_target(p_res uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
begin
 if exists(select 1 from tw_identity.multipart_upload_sessions where applicant_reservation_id=p_res) then raise exception 'Multipart cleanup requires dedicated worker' using errcode='42501';end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 select * into r from tw_identity.attachment_reservations where id=p_res and cleanup_requested_at is not null and released_at is null;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id and state in ('stored','committed') and generation is not null
 and not exists(select 1 from tw_identity.multipart_upload_sessions m where m.applicant_reservation_id=r.id);
 if not found then raise exception 'Unknown generation' using errcode='42501';end if;
 return jsonb_build_object('reservationId',r.id,'cleanupKey',r.cleanup_key,'destinationId',r.destination_id,'objectId',r.object_id,'generation',t.generation);
end $$;
create or replace function tw_identity.bound_output_cleanup_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;
begin
 if exists(select 1 from tw_identity.multipart_upload_sessions where output_reservation_id=p_res) then raise exception 'Multipart cleanup requires dedicated worker' using errcode='42501';end if;
 perform tw_identity.require_bound_storage_cleanup(p_destination,p_fingerprint,p_mode);
 select * into r from tw_identity.approval_output_reservations where id=p_res and destination_id=p_destination;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 d:=tw_identity.lock_output_draft(r.draft_id);
 select * into strict r from tw_identity.approval_output_reservations where id=p_res and draft_id=d.id for update;
 if exists(select 1 from tw_identity.multipart_upload_sessions where output_reservation_id=p_res) or r.destination_id is distinct from p_destination or r.cleanup_key is null or r.generation is null or r.released_at is not null then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 return jsonb_build_object('reservationId',r.id,'cleanupKey',r.cleanup_key,'destinationId',r.destination_id,'objectId',r.object_id,'generation',r.generation);
end $$;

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
 -- Committed generations require an explicit canonical removal request, not
 -- expiration. A completed release may be replayed after the parent advances.
 if s.canonical_committed_at is not null then
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and multipart_committed_cleanup_enabled) then raise exception 'Committed multipart cleanup unavailable' using errcode='42501';end if;
  if s.finished_generation is distinct from s.provider_file_id or s.finished_generation is null or (s.cleanup_kind is not null and s.cleanup_kind<>'delete') then raise exception 'Committed multipart evidence mismatch' using errcode='42501';end if;
  if s.applicant_reservation_id is not null then
   if not exists(select 1 from tw_identity.attachment_reservations r
    join tw_identity.attachment_transfer_attempts t on t.reservation_id=r.id
    join tw_identity.committed_attachments c on c.reservation_id=r.id
    join tw_identity.data_submissions d on d.id=r.submission_id
    where r.id=s.applicant_reservation_id and r.submission_id=s.submission_id and r.applicant_id=s.actor_id
    and r.object_id=s.object_id and r.destination_id=s.destination_id and r.expected_bytes=s.expected_bytes and r.expected_sha256=s.expected_sha256 and r.expected_mime=s.expected_mime and r.expires_at=s.expires_at
    and t.attempt_id=s.transfer_attempt_id and t.state='committed' and t.generation=s.finished_generation and t.committed_at=s.canonical_committed_at
    and c.id=s.canonical_attachment_id and c.committed_at=s.canonical_committed_at
    and r.cleanup_requested_at is not null and r.cleanup_key is not null and (s.cleanup_key is null or r.cleanup_key=s.cleanup_key)
    and ((s.capacity_released_at is null and r.released_at is null and r.multipart_cleanup_session_id is null and d.status='draft' and d.revision<2147483647)
      or (s.capacity_released_at is not null and r.released_at=s.capacity_released_at and r.multipart_cleanup_session_id=s.id and r.release_reason='verified_absent')))
   then raise exception 'Committed applicant cleanup unavailable' using errcode='42501';end if;
  else
   if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_cleanup_worker_enabled) then raise exception 'Output cleanup unavailable' using errcode='42501';end if;
   if not exists(select 1 from tw_identity.approval_output_reservations r join tw_identity.approval_output_drafts d on d.id=r.draft_id
    where r.id=s.output_reservation_id and r.draft_id=s.output_draft_id and d.submission_id=s.submission_id
    and r.object_id=s.object_id and r.destination_id=s.destination_id and r.expected_bytes=s.expected_bytes and r.expected_sha256=s.expected_sha256 and r.expected_mime=s.expected_mime and r.expires_at=s.expires_at
    and r.attempt_id=s.transfer_attempt_id and r.generation=s.finished_generation and r.committed_at=s.canonical_committed_at and r.attachment_id=s.canonical_attachment_id
    and r.cleanup_requested_at is not null and r.cleanup_key is not null and (s.cleanup_key is null or r.cleanup_key=s.cleanup_key)
    and ((s.capacity_released_at is null and r.released_at is null and r.multipart_cleanup_session_id is null and d.revision<2147483647
      and not exists(select 1 from tw_identity.approval_output_releases where draft_id=d.id))
      or (s.capacity_released_at is not null and r.released_at=s.capacity_released_at and r.multipart_cleanup_session_id=s.id)))
   then raise exception 'Committed staff cleanup unavailable' using errcode='42501';end if;
  end if;
  return s;
 end if;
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

create or replace function tw_identity.multipart_begin_cleanup(p_session uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;k text;requested_key uuid;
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
 if s.canonical_committed_at is not null then
  if k<>'delete' then raise exception 'Committed cleanup requires exact deletion' using errcode='42501';end if;
  if s.applicant_reservation_id is not null then
   select cleanup_key into strict requested_key from tw_identity.attachment_reservations where id=s.applicant_reservation_id;
  else
   select cleanup_key into strict requested_key from tw_identity.approval_output_reservations where id=s.output_reservation_id;
  end if;
  if requested_key is null then raise exception 'Cleanup request unavailable' using errcode='42501';end if;
 else requested_key:=gen_random_uuid();end if;
 update tw_identity.multipart_upload_sessions set cleanup_key=requested_key,cleanup_kind=k,cleanup_started_at=clock_timestamp() where id=s.id returning * into s;
 return tw_identity.multipart_cleanup_projection(s,k);
end $$;

-- Reuse existing exact durable absence marker and release receipt. The
-- canonical generation and attachment identity remain as historical evidence.
create or replace function tw_identity.multipart_release_capacity(p_session uuid,p_key uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_provider text,p_kind text) returns jsonb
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
 if s.canonical_committed_at is not null and (p_kind is distinct from 'delete' or not exists(select 1 from tw_identity.data_intake_gate where singleton and multipart_committed_cleanup_enabled)) then raise exception 'Committed multipart cleanup unavailable' using errcode='42501';end if;
 if s.capacity_released_at is not null then
  if (s.applicant_reservation_id is not null and (r.multipart_cleanup_session_id is distinct from s.id or r.released_at is distinct from s.capacity_released_at))
   or (s.output_reservation_id is not null and (o.multipart_cleanup_session_id is distinct from s.id or o.released_at is distinct from s.capacity_released_at)) then raise exception 'Multipart release inconsistency' using errcode='40001';end if;
  return tw_identity.multipart_release_receipt(s);
 end if;
 if exists(select 1 from tw_identity.multipart_upload_parts where session_id=s.id and confirmed_at is null) then raise exception 'Unresolved multipart part' using errcode='40001';end if;
 if s.applicant_reservation_id is not null then
  if d.id is distinct from s.submission_id or d.status<>'draft' or d.revision>=2147483647 or r.submission_id is distinct from s.submission_id or r.destination_id is distinct from s.destination_id
   or r.object_id is distinct from s.object_id or r.expected_bytes is distinct from s.expected_bytes or r.expected_sha256 is distinct from s.expected_sha256 or r.expected_mime is distinct from s.expected_mime or r.expires_at is distinct from s.expires_at
   or t.attempt_id is distinct from s.transfer_attempt_id or r.released_at is not null or r.multipart_cleanup_session_id is not null
   or (s.canonical_committed_at is null and (t.state<>'claimed' or t.generation is not null or (r.cleanup_requested_at is null and s.expires_at>clock_timestamp()) or exists(select 1 from tw_identity.committed_attachments where reservation_id=r.id)))
   or (s.canonical_committed_at is not null and (r.applicant_id is distinct from s.actor_id or r.cleanup_requested_at is null or r.cleanup_key is distinct from s.cleanup_key or t.state<>'committed' or t.generation is distinct from s.finished_generation or t.committed_at is distinct from s.canonical_committed_at
    or not exists(select 1 from tw_identity.committed_attachments c where c.reservation_id=r.id and c.id=s.canonical_attachment_id and c.committed_at=s.canonical_committed_at))) then raise exception 'Applicant multipart scope changed' using errcode='42501';end if;
  next_revision:=d.revision+1;
 else
  if od.submission_id is distinct from s.submission_id or od.revision>=2147483647 or o.draft_id is distinct from s.output_draft_id or o.destination_id is distinct from s.destination_id
   or o.object_id is distinct from s.object_id or o.expected_bytes is distinct from s.expected_bytes or o.expected_sha256 is distinct from s.expected_sha256 or o.expected_mime is distinct from s.expected_mime or o.expires_at is distinct from s.expires_at
   or o.attempt_id is distinct from s.transfer_attempt_id or o.released_at is not null or o.multipart_cleanup_session_id is not null
   or (s.canonical_committed_at is null and (o.generation is not null or o.committed_at is not null or o.attachment_id is not null or (o.cleanup_requested_at is null and s.expires_at>clock_timestamp())))
   or (s.canonical_committed_at is not null and (o.cleanup_requested_at is null or o.cleanup_key is distinct from s.cleanup_key or o.generation is distinct from s.finished_generation or o.committed_at is distinct from s.canonical_committed_at or o.attachment_id is distinct from s.canonical_attachment_id))
   or exists(select 1 from tw_identity.approval_output_releases where draft_id=od.id) then raise exception 'Staff multipart scope changed' using errcode='42501';end if;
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
revoke all on function tw_identity.attachment_cleanup_target(uuid),
 tw_identity.multipart_cleanup_context(uuid,uuid,text,text),
 tw_identity.multipart_begin_cleanup(uuid,uuid,text,text),
 tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Preserve the preexisting restricted bound-output cleanup grant, but its
-- target now explicitly refuses every multipart reservation.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.attachment_cleanup_target(uuid),tw_identity.bound_output_cleanup_target(uuid,uuid,text,text),tw_identity.multipart_cleanup_context(uuid,uuid,text,text),tw_identity.multipart_begin_cleanup(uuid,uuid,text,text),tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger')))<>25 then raise exception 'D2 committed multipart cleanup function inventory invalid';end if;
 if (select count(*) from pg_proc where oid in ('tw_identity.attachment_cleanup_target(uuid)'::regprocedure,'tw_identity.bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.multipart_cleanup_context(uuid,uuid,text,text)'::regprocedure,'tw_identity.multipart_begin_cleanup(uuid,uuid,text,text)'::regprocedure,'tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure) and prosecdef and provolatile='v' and 'search_path=""'=any(proconfig))<>5 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger'))) then raise exception 'D2 committed multipart cleanup function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger','attachment_cleanup_target','bound_output_cleanup_target')) loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 committed multipart cleanup public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 committed multipart cleanup function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 committed multipart cleanup private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 committed multipart cleanup Auth relation boundary failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled and not multipart_commit_enabled and not multipart_committed_cleanup_enabled) then raise exception 'D2 committed multipart cleanup requires all twenty-three gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 committed multipart cleanup requires restricted roles and no operational login';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass,'tw_identity.attachment_reservations'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.approval_output_reservations'::regclass) and relrowsecurity)<>5 then raise exception 'D2 committed multipart cleanup requires private tables';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and t.tgtype=19 and t.tgfoid='tw_identity.guard_multipart_legacy()'::regprocedure and ((t.tgname='multipart_legacy_attempt_guard' and t.tgrelid='tw_identity.attachment_transfer_attempts'::regclass) or (t.tgname='multipart_legacy_applicant_guard' and t.tgrelid='tw_identity.attachment_reservations'::regclass) or (t.tgname='multipart_legacy_output_guard' and t.tgrelid='tw_identity.approval_output_reservations'::regclass)))<>3 then raise exception 'D2 committed multipart cleanup legacy guards invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 committed multipart cleanup pending part index invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 committed multipart cleanup reservation size boundary changed';end if;
 if (select count(*) from pg_constraint where conrelid='tw_identity.multipart_upload_sessions'::regclass and convalidated and conname in ('multipart_canonical_commit_shape','multipart_upload_sessions_canonical_attachment_id_key'))<>2 then raise exception 'D2 committed multipart cleanup constraints invalid';end if;
 if not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='multipart_commit_enabled' and is_nullable='NO' and data_type='boolean' and column_default='false') then raise exception 'D2 committed multipart cleanup gate invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 committed multipart cleanup prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 committed multipart cleanup prerequisite cleanup allowlist invalid';end if;
 -- Negative check with all features disabled; no synthetic users or records.
 begin
  perform tw_identity.multipart_begin_cleanup(null,null,null,null);
  raise exception 'D2 committed multipart cleanup accepted disabled begin';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart cleanup unavailable' then raise;end if;
 end;
 if not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='multipart_committed_cleanup_enabled' and is_nullable='NO' and data_type='boolean' and column_default='false') or not exists(select 1 from pg_constraint where conrelid='tw_identity.approval_output_reservations'::regclass and conname='output_multipart_release_shape' and convalidated) then raise exception 'D2 committed multipart cleanup new gate or output constraint invalid';end if;
end $guard$;
commit;
