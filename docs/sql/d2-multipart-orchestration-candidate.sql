-- Private orchestration boundary. No grants until multipart cleanup and live
-- provider / restricted TLS verification are complete.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart orchestration requires all twenty-one gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 multipart orchestration requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('guard_multipart_legacy','multipart_work_projection','multipart_begin_work','multipart_scoped_work','multipart_record_evidence')) or exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='multipart_upload_sessions' and column_name='finished_generation') or exists(select 1 from pg_trigger where not tgisinternal and tgname in ('multipart_legacy_attempt_guard','multipart_legacy_applicant_guard','multipart_legacy_output_guard')) then raise exception 'D2 multipart orchestration objects already exist';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass,'tw_identity.attachment_reservations'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.approval_output_reservations'::regclass) and relrowsecurity)<>5 then raise exception 'D2 multipart orchestration requires private tables';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 multipart orchestration pending part index invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 multipart orchestration reservation size boundary changed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart orchestration prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart orchestration prerequisite cleanup allowlist invalid';end if;
end $guard$;
alter table tw_identity.multipart_upload_sessions add column finished_generation text,
 add constraint multipart_finished_generation check(finished_generation is null or
 (state='finalize_pending' and finished_generation=provider_file_id and char_length(finished_generation) between 1 and 512 and finished_generation ~ '^[A-Za-z0-9._-]+));

-- Do not let single-object marker, commit or cleanup functions accidentally
-- consume a multipart claim. A later dedicated atomic commit/cleanup migration
-- must replace these guards with its own narrowly authorized transition.
create function tw_identity.guard_multipart_legacy() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='attachment_transfer_attempts' then
  if exists(select 1 from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.reservation_id) then
   raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';
  end if;
 elsif tg_table_name='attachment_reservations' then
  if new.released_at is distinct from old.released_at and exists(select 1 from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.id) then
   raise exception 'Multipart cleanup requires dedicated transition' using errcode='42501';
  end if;
 elsif tg_table_name='approval_output_reservations' then
  if (new.generation is distinct from old.generation or new.committed_at is distinct from old.committed_at or new.attachment_id is distinct from old.attachment_id or new.released_at is distinct from old.released_at or new.attempt_id is distinct from old.attempt_id)
   and exists(select 1 from tw_identity.multipart_upload_sessions where output_reservation_id=old.id) then
   raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';
  end if;
 end if;
 return new;
end $$;
create trigger multipart_legacy_attempt_guard before update on tw_identity.attachment_transfer_attempts for each row execute function tw_identity.guard_multipart_legacy();
create trigger multipart_legacy_applicant_guard before update on tw_identity.attachment_reservations for each row execute function tw_identity.guard_multipart_legacy();
create trigger multipart_legacy_output_guard before update on tw_identity.approval_output_reservations for each row execute function tw_identity.guard_multipart_legacy();

-- Internal-only envelope. Never return this projection from HTTP.
create function tw_identity.multipart_work_projection(s tw_identity.multipart_upload_sessions,p_action text,p_part_attempt uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare intents jsonb:='[]'::jsonb;
begin
 if p_action='finish' then
  select coalesce(jsonb_agg(jsonb_build_object('partNumber',p.part_number,'offset',p.byte_offset,'bytes',p.byte_length,'sha1',p.sha1,'sha256',p.sha256) order by p.part_number),'[]'::jsonb)
  into intents from tw_identity.multipart_upload_parts p where p.session_id=s.id and p.confirmed_at is not null;
 end if;
 return jsonb_build_object('action',p_action,'progress',tw_identity.multipart_progress(s),
 'target',jsonb_build_object('sessionId',s.id,'objectId',s.object_id,'destinationId',s.destination_id,'bytes',s.expected_bytes,'partBytes',s.part_bytes,'partCount',s.part_count,'sha256',s.expected_sha256,'expiresAt',floor(extract(epoch from s.expires_at)*1000)::bigint),
 'transferAttemptId',s.transfer_attempt_id,'fingerprint',s.binding_fingerprint,'mode',s.binding_mode,
 'providerId',s.provider_file_id,'partAttemptId',p_part_attempt,'intents',intents,'finished',s.finished_generation is not null);
end $$;
create function tw_identity.multipart_begin_work(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v jsonb;s tw_identity.multipart_upload_sessions%rowtype;
begin
 v:=tw_identity.multipart_begin(p_submission,p_draft,p_res,p_case_revision,p_revision);
 s:=tw_identity.multipart_context((v->'progress'->>'sessionId')::uuid);
 return tw_identity.multipart_work_projection(s,case when v->>'action'='start' then 'start' when s.state='start_pending' then 'reconcile_start' else 'status' end);
end $$;

-- Explicit resource scope checked before invoking any command.
create function tw_identity.multipart_scoped_work(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_kind text,p_part integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;v jsonb;action text;part_attempt uuid;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.submission_id is distinct from p_submission or s.output_draft_id is distinct from p_draft or coalesce(s.applicant_reservation_id,s.output_reservation_id) is distinct from p_res
 or s.case_revision is distinct from p_case_revision or s.draft_revision is distinct from p_revision then raise exception 'Multipart scope mismatch' using errcode='42501';end if;
 if p_kind='part' then
  if s.finished_generation is not null then raise exception 'Multipart finished' using errcode='40001';end if;
  v:=tw_identity.multipart_claim_part(s.id,p_part,p_offset,p_bytes,p_sha1,p_sha256);
  action:=v->>'action';part_attempt:=(v->>'partAttemptId')::uuid;
 elsif p_kind='finish' then
  if s.finished_generation is not null then action:='finished';
  else v:=tw_identity.multipart_begin_finalize(s.id);action:=case when v->>'action'='finish' then 'finish' else 'reconcile_finish' end;end if;
 elsif p_kind='status' then action:='status';
 else raise exception 'Invalid multipart command' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session;
 return tw_identity.multipart_work_projection(s,action,part_attempt);
end $$;

-- Actor-independent fact recording, not a grant or write authorization. Pin
-- exact immutable session coordinates; retain facts after expiry/gate changes.
-- No update to canonical reservation evidence or release of capacity.
create function tw_identity.multipart_record_evidence(p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;
begin
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.transfer_attempt_id is distinct from p_attempt or s.object_id is distinct from p_object or s.destination_id is distinct from p_destination or s.binding_fingerprint is distinct from p_fingerprint or s.binding_mode is distinct from p_mode
 or p_provider is null or (char_length(p_provider) not between 1 and 512 or p_provider !~ '^[A-Za-z0-9._-]+ then raise exception 'Multipart evidence mismatch' using errcode='42501';end if;
 if p_kind='start' then
  perform tw_identity.multipart_record_started(s.id,p_provider);
 elsif p_kind='part' then
  select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
  if not found or p.sha256 is distinct from p_sha256 then raise exception 'Multipart part evidence mismatch' using errcode='42501';end if;
  perform tw_identity.multipart_confirm_part(s.id,p_part_attempt,p_provider,p_number,p_bytes,p_sha1);
 elsif p_kind='finish' then
  if s.state<>'finalize_pending' or s.provider_file_id is distinct from p_provider or s.expected_bytes is distinct from p_bytes or s.expected_sha256 is distinct from p_sha256
   then raise exception 'Multipart finish evidence mismatch' using errcode='42501';end if;
  update tw_identity.multipart_upload_sessions set finished_generation=p_provider where id=s.id and finished_generation is null;
 else raise exception 'Invalid evidence kind' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session;
 return tw_identity.multipart_progress(s);
end $$;
revoke all on function tw_identity.guard_multipart_legacy(),tw_identity.multipart_work_projection(tw_identity.multipart_upload_sessions,text,uuid),tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer),tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Keep orchestration and evidence functions ungranted; no operational activation.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.guard_multipart_legacy(),tw_identity.multipart_work_projection(tw_identity.multipart_upload_sessions,text,uuid),tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer),tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from service_role';
 end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and t.tgtype=19 and t.tgfoid='tw_identity.guard_multipart_legacy()'::regprocedure and ((t.tgname='multipart_legacy_attempt_guard' and t.tgrelid='tw_identity.attachment_transfer_attempts'::regclass) or (t.tgname='multipart_legacy_applicant_guard' and t.tgrelid='tw_identity.attachment_reservations'::regclass) or (t.tgname='multipart_legacy_output_guard' and t.tgrelid='tw_identity.approval_output_reservations'::regclass)))<>3 then raise exception 'D2 multipart orchestration legacy guards invalid';end if;
 if not exists(select 1 from pg_constraint where conrelid='tw_identity.multipart_upload_sessions'::regclass and conname='multipart_finished_generation' and contype='c' and convalidated) or not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='multipart_upload_sessions' and column_name='finished_generation' and data_type='text' and is_nullable='YES') then raise exception 'D2 multipart orchestration evidence constraint invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('guard_multipart_legacy','multipart_work_projection','multipart_begin_work','multipart_scoped_work','multipart_record_evidence') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='multipart_work_projection' and p.provolatile='s') or (p.proname<>'multipart_work_projection' and p.provolatile='v')))<>5 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger'))) then raise exception 'D2 multipart orchestration function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger')) loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 multipart orchestration public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 multipart orchestration function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart orchestration private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart orchestration Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart orchestration prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart orchestration prerequisite cleanup allowlist invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 multipart orchestration reservation size boundary changed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart orchestration changed disabled gates';end if;
 -- Migration-owner negative checks; no provider evidence or fixture rows.
 begin
  perform tw_identity.multipart_begin_work(null,null,null,1,1);
  raise exception 'D2 multipart orchestration disabled begin accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_scoped_work(null,null,null,1,1,null,'status',null,null,null,null,null);
  raise exception 'D2 multipart orchestration disabled scoped work accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_record_evidence(null,null,null,null,null,null,'start',null,null,null,null,null,null);
  raise exception 'D2 multipart orchestration absent session accepted';
 exception when no_data_found then null;
 end;
end $guard$;
commit;
));

-- Do not let single-object marker, commit or cleanup functions accidentally
-- consume a multipart claim. A later dedicated atomic commit/cleanup migration
-- must replace these guards with its own narrowly authorized transition.
create function tw_identity.guard_multipart_legacy() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='attachment_transfer_attempts' then
  if exists(select 1 from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.reservation_id) then
   raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';
  end if;
 elsif tg_table_name='attachment_reservations' then
  if new.released_at is distinct from old.released_at and exists(select 1 from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.id) then
   raise exception 'Multipart cleanup requires dedicated transition' using errcode='42501';
  end if;
 elsif tg_table_name='approval_output_reservations' then
  if (new.generation is distinct from old.generation or new.committed_at is distinct from old.committed_at or new.attachment_id is distinct from old.attachment_id or new.released_at is distinct from old.released_at or new.attempt_id is distinct from old.attempt_id)
   and exists(select 1 from tw_identity.multipart_upload_sessions where output_reservation_id=old.id) then
   raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';
  end if;
 end if;
 return new;
end $$;
create trigger multipart_legacy_attempt_guard before update on tw_identity.attachment_transfer_attempts for each row execute function tw_identity.guard_multipart_legacy();
create trigger multipart_legacy_applicant_guard before update on tw_identity.attachment_reservations for each row execute function tw_identity.guard_multipart_legacy();
create trigger multipart_legacy_output_guard before update on tw_identity.approval_output_reservations for each row execute function tw_identity.guard_multipart_legacy();

-- Internal-only envelope. Never return this projection from HTTP.
create function tw_identity.multipart_work_projection(s tw_identity.multipart_upload_sessions,p_action text,p_part_attempt uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare intents jsonb:='[]'::jsonb;
begin
 if p_action='finish' then
  select coalesce(jsonb_agg(jsonb_build_object('partNumber',p.part_number,'offset',p.byte_offset,'bytes',p.byte_length,'sha1',p.sha1,'sha256',p.sha256) order by p.part_number),'[]'::jsonb)
  into intents from tw_identity.multipart_upload_parts p where p.session_id=s.id and p.confirmed_at is not null;
 end if;
 return jsonb_build_object('action',p_action,'progress',tw_identity.multipart_progress(s),
 'target',jsonb_build_object('sessionId',s.id,'objectId',s.object_id,'destinationId',s.destination_id,'bytes',s.expected_bytes,'partBytes',s.part_bytes,'partCount',s.part_count,'sha256',s.expected_sha256,'expiresAt',floor(extract(epoch from s.expires_at)*1000)::bigint),
 'transferAttemptId',s.transfer_attempt_id,'fingerprint',s.binding_fingerprint,'mode',s.binding_mode,
 'providerId',s.provider_file_id,'partAttemptId',p_part_attempt,'intents',intents,'finished',s.finished_generation is not null);
end $$;
create function tw_identity.multipart_begin_work(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v jsonb;s tw_identity.multipart_upload_sessions%rowtype;
begin
 v:=tw_identity.multipart_begin(p_submission,p_draft,p_res,p_case_revision,p_revision);
 s:=tw_identity.multipart_context((v->'progress'->>'sessionId')::uuid);
 return tw_identity.multipart_work_projection(s,case when v->>'action'='start' then 'start' when s.state='start_pending' then 'reconcile_start' else 'status' end);
end $$;

-- Explicit resource scope checked before invoking any command.
create function tw_identity.multipart_scoped_work(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_kind text,p_part integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;v jsonb;action text;part_attempt uuid;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.submission_id is distinct from p_submission or s.output_draft_id is distinct from p_draft or coalesce(s.applicant_reservation_id,s.output_reservation_id) is distinct from p_res
 or s.case_revision is distinct from p_case_revision or s.draft_revision is distinct from p_revision then raise exception 'Multipart scope mismatch' using errcode='42501';end if;
 if p_kind='part' then
  if s.finished_generation is not null then raise exception 'Multipart finished' using errcode='40001';end if;
  v:=tw_identity.multipart_claim_part(s.id,p_part,p_offset,p_bytes,p_sha1,p_sha256);
  action:=v->>'action';part_attempt:=(v->>'partAttemptId')::uuid;
 elsif p_kind='finish' then
  if s.finished_generation is not null then action:='finished';
  else v:=tw_identity.multipart_begin_finalize(s.id);action:=case when v->>'action'='finish' then 'finish' else 'reconcile_finish' end;end if;
 elsif p_kind='status' then action:='status';
 else raise exception 'Invalid multipart command' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session;
 return tw_identity.multipart_work_projection(s,action,part_attempt);
end $$;

-- Actor-independent fact recording, not a grant or write authorization. Pin
-- exact immutable session coordinates; retain facts after expiry/gate changes.
-- No update to canonical reservation evidence or release of capacity.
create function tw_identity.multipart_record_evidence(p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;
begin
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.transfer_attempt_id is distinct from p_attempt or s.object_id is distinct from p_object or s.destination_id is distinct from p_destination or s.binding_fingerprint is distinct from p_fingerprint or s.binding_mode is distinct from p_mode
 or p_provider is null or p_provider !~ '^[A-Za-z0-9._-]{1,512}$' then raise exception 'Multipart evidence mismatch' using errcode='42501';end if;
 if p_kind='start' then
  perform tw_identity.multipart_record_started(s.id,p_provider);
 elsif p_kind='part' then
  select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
  if not found or p.sha256 is distinct from p_sha256 then raise exception 'Multipart part evidence mismatch' using errcode='42501';end if;
  perform tw_identity.multipart_confirm_part(s.id,p_part_attempt,p_provider,p_number,p_bytes,p_sha1);
 elsif p_kind='finish' then
  if s.state<>'finalize_pending' or s.provider_file_id is distinct from p_provider or s.expected_bytes is distinct from p_bytes or s.expected_sha256 is distinct from p_sha256
   then raise exception 'Multipart finish evidence mismatch' using errcode='42501';end if;
  update tw_identity.multipart_upload_sessions set finished_generation=p_provider where id=s.id and finished_generation is null;
 else raise exception 'Invalid evidence kind' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session;
 return tw_identity.multipart_progress(s);
end $$;
revoke all on function tw_identity.guard_multipart_legacy(),tw_identity.multipart_work_projection(tw_identity.multipart_upload_sessions,text,uuid),tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer),tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Keep orchestration and evidence functions ungranted; no operational activation.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.guard_multipart_legacy(),tw_identity.multipart_work_projection(tw_identity.multipart_upload_sessions,text,uuid),tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer),tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from service_role';
 end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and t.tgtype=19 and t.tgfoid='tw_identity.guard_multipart_legacy()'::regprocedure and ((t.tgname='multipart_legacy_attempt_guard' and t.tgrelid='tw_identity.attachment_transfer_attempts'::regclass) or (t.tgname='multipart_legacy_applicant_guard' and t.tgrelid='tw_identity.attachment_reservations'::regclass) or (t.tgname='multipart_legacy_output_guard' and t.tgrelid='tw_identity.approval_output_reservations'::regclass)))<>3 then raise exception 'D2 multipart orchestration legacy guards invalid';end if;
 if not exists(select 1 from pg_constraint where conrelid='tw_identity.multipart_upload_sessions'::regclass and conname='multipart_finished_generation' and contype='c' and convalidated) or not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='multipart_upload_sessions' and column_name='finished_generation' and data_type='text' and is_nullable='YES') then raise exception 'D2 multipart orchestration evidence constraint invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('guard_multipart_legacy','multipart_work_projection','multipart_begin_work','multipart_scoped_work','multipart_record_evidence') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='multipart_work_projection' and p.provolatile='s') or (p.proname<>'multipart_work_projection' and p.provolatile='v')))<>5 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger'))) then raise exception 'D2 multipart orchestration function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger')) loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 multipart orchestration public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 multipart orchestration function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart orchestration private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart orchestration Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart orchestration prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart orchestration prerequisite cleanup allowlist invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 multipart orchestration reservation size boundary changed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart orchestration changed disabled gates';end if;
 -- Migration-owner negative checks; no provider evidence or fixture rows.
 begin
  perform tw_identity.multipart_begin_work(null,null,null,1,1);
  raise exception 'D2 multipart orchestration disabled begin accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_scoped_work(null,null,null,1,1,null,'status',null,null,null,null,null);
  raise exception 'D2 multipart orchestration disabled scoped work accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_record_evidence(null,null,null,null,null,null,'start',null,null,null,null,null,null);
  raise exception 'D2 multipart orchestration absent session accepted';
 exception when no_data_found then null;
 end;
end $guard$;
commit;
) then raise exception 'Multipart evidence mismatch' using errcode='42501';end if;
 if p_kind='start' then
  perform tw_identity.multipart_record_started(s.id,p_provider);
 elsif p_kind='part' then
  select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
  if not found or p.sha256 is distinct from p_sha256 then raise exception 'Multipart part evidence mismatch' using errcode='42501';end if;
  perform tw_identity.multipart_confirm_part(s.id,p_part_attempt,p_provider,p_number,p_bytes,p_sha1);
 elsif p_kind='finish' then
  if s.state<>'finalize_pending' or s.provider_file_id is distinct from p_provider or s.expected_bytes is distinct from p_bytes or s.expected_sha256 is distinct from p_sha256
   then raise exception 'Multipart finish evidence mismatch' using errcode='42501';end if;
  update tw_identity.multipart_upload_sessions set finished_generation=p_provider where id=s.id and finished_generation is null;
 else raise exception 'Invalid evidence kind' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session;
 return tw_identity.multipart_progress(s);
end $$;
revoke all on function tw_identity.guard_multipart_legacy(),tw_identity.multipart_work_projection(tw_identity.multipart_upload_sessions,text,uuid),tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer),tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Keep orchestration and evidence functions ungranted; no operational activation.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.guard_multipart_legacy(),tw_identity.multipart_work_projection(tw_identity.multipart_upload_sessions,text,uuid),tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer),tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from service_role';
 end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and t.tgtype=19 and t.tgfoid='tw_identity.guard_multipart_legacy()'::regprocedure and ((t.tgname='multipart_legacy_attempt_guard' and t.tgrelid='tw_identity.attachment_transfer_attempts'::regclass) or (t.tgname='multipart_legacy_applicant_guard' and t.tgrelid='tw_identity.attachment_reservations'::regclass) or (t.tgname='multipart_legacy_output_guard' and t.tgrelid='tw_identity.approval_output_reservations'::regclass)))<>3 then raise exception 'D2 multipart orchestration legacy guards invalid';end if;
 if not exists(select 1 from pg_constraint where conrelid='tw_identity.multipart_upload_sessions'::regclass and conname='multipart_finished_generation' and contype='c' and convalidated) or not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='multipart_upload_sessions' and column_name='finished_generation' and data_type='text' and is_nullable='YES') then raise exception 'D2 multipart orchestration evidence constraint invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('guard_multipart_legacy','multipart_work_projection','multipart_begin_work','multipart_scoped_work','multipart_record_evidence') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='multipart_work_projection' and p.provolatile='s') or (p.proname<>'multipart_work_projection' and p.provolatile='v')))<>5 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger'))) then raise exception 'D2 multipart orchestration function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger')) loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 multipart orchestration public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 multipart orchestration function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart orchestration private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart orchestration Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart orchestration prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart orchestration prerequisite cleanup allowlist invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 multipart orchestration reservation size boundary changed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart orchestration changed disabled gates';end if;
 -- Migration-owner negative checks; no provider evidence or fixture rows.
 begin
  perform tw_identity.multipart_begin_work(null,null,null,1,1);
  raise exception 'D2 multipart orchestration disabled begin accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_scoped_work(null,null,null,1,1,null,'status',null,null,null,null,null);
  raise exception 'D2 multipart orchestration disabled scoped work accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_record_evidence(null,null,null,null,null,null,'start',null,null,null,null,null,null);
  raise exception 'D2 multipart orchestration absent session accepted';
 exception when no_data_found then null;
 end;
end $guard$;
commit;
));

-- Do not let single-object marker, commit or cleanup functions accidentally
-- consume a multipart claim. A later dedicated atomic commit/cleanup migration
-- must replace these guards with its own narrowly authorized transition.
create function tw_identity.guard_multipart_legacy() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='attachment_transfer_attempts' then
  if exists(select 1 from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.reservation_id) then
   raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';
  end if;
 elsif tg_table_name='attachment_reservations' then
  if new.released_at is distinct from old.released_at and exists(select 1 from tw_identity.multipart_upload_sessions where applicant_reservation_id=old.id) then
   raise exception 'Multipart cleanup requires dedicated transition' using errcode='42501';
  end if;
 elsif tg_table_name='approval_output_reservations' then
  if (new.generation is distinct from old.generation or new.committed_at is distinct from old.committed_at or new.attachment_id is distinct from old.attachment_id or new.released_at is distinct from old.released_at or new.attempt_id is distinct from old.attempt_id)
   and exists(select 1 from tw_identity.multipart_upload_sessions where output_reservation_id=old.id) then
   raise exception 'Multipart evidence requires dedicated transition' using errcode='42501';
  end if;
 end if;
 return new;
end $$;
create trigger multipart_legacy_attempt_guard before update on tw_identity.attachment_transfer_attempts for each row execute function tw_identity.guard_multipart_legacy();
create trigger multipart_legacy_applicant_guard before update on tw_identity.attachment_reservations for each row execute function tw_identity.guard_multipart_legacy();
create trigger multipart_legacy_output_guard before update on tw_identity.approval_output_reservations for each row execute function tw_identity.guard_multipart_legacy();

-- Internal-only envelope. Never return this projection from HTTP.
create function tw_identity.multipart_work_projection(s tw_identity.multipart_upload_sessions,p_action text,p_part_attempt uuid default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare intents jsonb:='[]'::jsonb;
begin
 if p_action='finish' then
  select coalesce(jsonb_agg(jsonb_build_object('partNumber',p.part_number,'offset',p.byte_offset,'bytes',p.byte_length,'sha1',p.sha1,'sha256',p.sha256) order by p.part_number),'[]'::jsonb)
  into intents from tw_identity.multipart_upload_parts p where p.session_id=s.id and p.confirmed_at is not null;
 end if;
 return jsonb_build_object('action',p_action,'progress',tw_identity.multipart_progress(s),
 'target',jsonb_build_object('sessionId',s.id,'objectId',s.object_id,'destinationId',s.destination_id,'bytes',s.expected_bytes,'partBytes',s.part_bytes,'partCount',s.part_count,'sha256',s.expected_sha256,'expiresAt',floor(extract(epoch from s.expires_at)*1000)::bigint),
 'transferAttemptId',s.transfer_attempt_id,'fingerprint',s.binding_fingerprint,'mode',s.binding_mode,
 'providerId',s.provider_file_id,'partAttemptId',p_part_attempt,'intents',intents,'finished',s.finished_generation is not null);
end $$;
create function tw_identity.multipart_begin_work(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v jsonb;s tw_identity.multipart_upload_sessions%rowtype;
begin
 v:=tw_identity.multipart_begin(p_submission,p_draft,p_res,p_case_revision,p_revision);
 s:=tw_identity.multipart_context((v->'progress'->>'sessionId')::uuid);
 return tw_identity.multipart_work_projection(s,case when v->>'action'='start' then 'start' when s.state='start_pending' then 'reconcile_start' else 'status' end);
end $$;

-- Explicit resource scope checked before invoking any command.
create function tw_identity.multipart_scoped_work(p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_session uuid,p_kind text,p_part integer,p_offset bigint,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;v jsonb;action text;part_attempt uuid;
begin
 s:=tw_identity.multipart_context(p_session);
 if s.submission_id is distinct from p_submission or s.output_draft_id is distinct from p_draft or coalesce(s.applicant_reservation_id,s.output_reservation_id) is distinct from p_res
 or s.case_revision is distinct from p_case_revision or s.draft_revision is distinct from p_revision then raise exception 'Multipart scope mismatch' using errcode='42501';end if;
 if p_kind='part' then
  if s.finished_generation is not null then raise exception 'Multipart finished' using errcode='40001';end if;
  v:=tw_identity.multipart_claim_part(s.id,p_part,p_offset,p_bytes,p_sha1,p_sha256);
  action:=v->>'action';part_attempt:=(v->>'partAttemptId')::uuid;
 elsif p_kind='finish' then
  if s.finished_generation is not null then action:='finished';
  else v:=tw_identity.multipart_begin_finalize(s.id);action:=case when v->>'action'='finish' then 'finish' else 'reconcile_finish' end;end if;
 elsif p_kind='status' then action:='status';
 else raise exception 'Invalid multipart command' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session;
 return tw_identity.multipart_work_projection(s,action,part_attempt);
end $$;

-- Actor-independent fact recording, not a grant or write authorization. Pin
-- exact immutable session coordinates; retain facts after expiry/gate changes.
-- No update to canonical reservation evidence or release of capacity.
create function tw_identity.multipart_record_evidence(p_session uuid,p_attempt uuid,p_object uuid,p_destination uuid,p_fingerprint text,p_mode text,p_kind text,p_provider text,p_part_attempt uuid,p_number integer,p_bytes bigint,p_sha1 text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;
begin
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.transfer_attempt_id is distinct from p_attempt or s.object_id is distinct from p_object or s.destination_id is distinct from p_destination or s.binding_fingerprint is distinct from p_fingerprint or s.binding_mode is distinct from p_mode
 or p_provider is null or p_provider !~ '^[A-Za-z0-9._-]{1,512}$' then raise exception 'Multipart evidence mismatch' using errcode='42501';end if;
 if p_kind='start' then
  perform tw_identity.multipart_record_started(s.id,p_provider);
 elsif p_kind='part' then
  select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
  if not found or p.sha256 is distinct from p_sha256 then raise exception 'Multipart part evidence mismatch' using errcode='42501';end if;
  perform tw_identity.multipart_confirm_part(s.id,p_part_attempt,p_provider,p_number,p_bytes,p_sha1);
 elsif p_kind='finish' then
  if s.state<>'finalize_pending' or s.provider_file_id is distinct from p_provider or s.expected_bytes is distinct from p_bytes or s.expected_sha256 is distinct from p_sha256
   then raise exception 'Multipart finish evidence mismatch' using errcode='42501';end if;
  update tw_identity.multipart_upload_sessions set finished_generation=p_provider where id=s.id and finished_generation is null;
 else raise exception 'Invalid evidence kind' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session;
 return tw_identity.multipart_progress(s);
end $$;
revoke all on function tw_identity.guard_multipart_legacy(),tw_identity.multipart_work_projection(tw_identity.multipart_upload_sessions,text,uuid),tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer),tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Keep orchestration and evidence functions ungranted; no operational activation.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.guard_multipart_legacy(),tw_identity.multipart_work_projection(tw_identity.multipart_upload_sessions,text,uuid),tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer),tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text) from service_role';
 end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and t.tgtype=19 and t.tgfoid='tw_identity.guard_multipart_legacy()'::regprocedure and ((t.tgname='multipart_legacy_attempt_guard' and t.tgrelid='tw_identity.attachment_transfer_attempts'::regclass) or (t.tgname='multipart_legacy_applicant_guard' and t.tgrelid='tw_identity.attachment_reservations'::regclass) or (t.tgname='multipart_legacy_output_guard' and t.tgrelid='tw_identity.approval_output_reservations'::regclass)))<>3 then raise exception 'D2 multipart orchestration legacy guards invalid';end if;
 if not exists(select 1 from pg_constraint where conrelid='tw_identity.multipart_upload_sessions'::regclass and conname='multipart_finished_generation' and contype='c' and convalidated) or not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='multipart_upload_sessions' and column_name='finished_generation' and data_type='text' and is_nullable='YES') then raise exception 'D2 multipart orchestration evidence constraint invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('guard_multipart_legacy','multipart_work_projection','multipart_begin_work','multipart_scoped_work','multipart_record_evidence') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='multipart_work_projection' and p.provolatile='s') or (p.proname<>'multipart_work_projection' and p.provolatile='v')))<>5 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger'))) then raise exception 'D2 multipart orchestration function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger')) loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 multipart orchestration public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 multipart orchestration function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart orchestration private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart orchestration Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart orchestration prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart orchestration prerequisite cleanup allowlist invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 multipart orchestration reservation size boundary changed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled) then raise exception 'D2 multipart orchestration changed disabled gates';end if;
 -- Migration-owner negative checks; no provider evidence or fixture rows.
 begin
  perform tw_identity.multipart_begin_work(null,null,null,1,1);
  raise exception 'D2 multipart orchestration disabled begin accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_scoped_work(null,null,null,1,1,null,'status',null,null,null,null,null);
  raise exception 'D2 multipart orchestration disabled scoped work accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Multipart unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.multipart_record_evidence(null,null,null,null,null,null,'start',null,null,null,null,null,null);
  raise exception 'D2 multipart orchestration absent session accepted';
 exception when no_data_found then null;
 end;
end $guard$;
commit;
