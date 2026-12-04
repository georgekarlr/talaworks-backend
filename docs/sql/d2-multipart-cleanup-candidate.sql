-- Private multipart cleanup foundation. No grants, live activation or capacity
-- release. Only a quiescent acknowledged session can authorize one removal.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart cleanup requires all twenty-one gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 multipart cleanup requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('multipart_cleanup_projection','multipart_cleanup_context','multipart_begin_cleanup','multipart_record_cleanup_absent')) or exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='multipart_upload_sessions' and column_name in ('cleanup_key','cleanup_kind','cleanup_started_at','cleanup_absent_at')) then raise exception 'D2 multipart cleanup objects already exist';end if;
 if not exists(select 1 from pg_proc where oid='tw_identity.multipart_context(uuid)'::regprocedure and prosecdef and provolatile='v' and 'search_path=""'=any(proconfig)) then raise exception 'D2 multipart cleanup context prerequisite invalid';end if;
 if not exists(select 1 from pg_constraint where conrelid='tw_identity.multipart_upload_sessions'::regclass and conname='multipart_finished_generation' and convalidated) then raise exception 'D2 multipart cleanup finish constraint missing';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass,'tw_identity.attachment_reservations'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.approval_output_reservations'::regclass) and relrowsecurity)<>5 then raise exception 'D2 multipart cleanup requires private tables';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and t.tgtype=19 and t.tgfoid='tw_identity.guard_multipart_legacy()'::regprocedure and ((t.tgname='multipart_legacy_attempt_guard' and t.tgrelid='tw_identity.attachment_transfer_attempts'::regclass) or (t.tgname='multipart_legacy_applicant_guard' and t.tgrelid='tw_identity.attachment_reservations'::regclass) or (t.tgname='multipart_legacy_output_guard' and t.tgrelid='tw_identity.approval_output_reservations'::regclass)))<>3 then raise exception 'D2 multipart cleanup legacy guards invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 multipart cleanup pending part index invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 multipart cleanup reservation size boundary changed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart cleanup prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart cleanup prerequisite cleanup allowlist invalid';end if;
end $guard$;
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
-- No worker grants or capacity release until dedicated recovery and integration.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.multipart_context(uuid),tw_identity.multipart_cleanup_projection(tw_identity.multipart_upload_sessions,text),tw_identity.multipart_cleanup_context(uuid,uuid,text,text),tw_identity.multipart_begin_cleanup(uuid,uuid,text,text),tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text) from service_role';
 end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and t.tgtype=19 and t.tgfoid='tw_identity.guard_multipart_legacy()'::regprocedure and ((t.tgname='multipart_legacy_attempt_guard' and t.tgrelid='tw_identity.attachment_transfer_attempts'::regclass) or (t.tgname='multipart_legacy_applicant_guard' and t.tgrelid='tw_identity.attachment_reservations'::regclass) or (t.tgname='multipart_legacy_output_guard' and t.tgrelid='tw_identity.approval_output_reservations'::regclass)))<>3 then raise exception 'D2 multipart cleanup legacy guards invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 multipart cleanup pending part index invalid';end if;
 if (select count(*) from information_schema.columns where table_schema='tw_identity' and table_name='multipart_upload_sessions' and is_nullable='YES' and ((column_name='cleanup_key' and data_type='uuid') or (column_name='cleanup_kind' and data_type='text') or (column_name in ('cleanup_started_at','cleanup_absent_at') and data_type='timestamp with time zone')))<>4 then raise exception 'D2 multipart cleanup columns invalid';end if;
 if (select count(*) from pg_constraint where conrelid='tw_identity.multipart_upload_sessions'::regclass and convalidated and conname in ('multipart_cleanup_state','multipart_upload_sessions_cleanup_key_key','multipart_upload_sessions_cleanup_kind_check'))<>3 then raise exception 'D2 multipart cleanup constraints invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('multipart_context','multipart_cleanup_projection','multipart_cleanup_context','multipart_begin_cleanup','multipart_record_cleanup_absent') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='multipart_cleanup_projection' and p.provolatile='s') or (p.proname<>'multipart_cleanup_projection' and p.provolatile='v')))<>5 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger'))) then raise exception 'D2 multipart cleanup function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger')) loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 multipart cleanup public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 multipart cleanup function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart cleanup private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart cleanup Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart cleanup prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart cleanup prerequisite cleanup allowlist invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 multipart cleanup reservation size boundary changed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart cleanup changed disabled gates';end if;
 -- Disabled boundary checks only, no live provider calls or fixtures.
 begin
  perform tw_identity.multipart_begin_cleanup(null,null,null,'talaworks_managed');
  raise exception 'D2 multipart cleanup disabled managed cleanup accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart cleanup unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_begin_cleanup(null,null,null,'byos');
  raise exception 'D2 multipart cleanup disabled BYOS cleanup accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart cleanup unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_record_cleanup_absent(null,null,null,null,null,null,'talaworks_managed',null,'cancel');
  raise exception 'D2 multipart cleanup disabled absence recording accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart cleanup unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_context(null::uuid);
  raise exception 'D2 multipart cleanup disabled upload context accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
end $guard$;
commit;
