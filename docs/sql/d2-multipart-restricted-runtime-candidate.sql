-- Restricted multipart runtime boundary; no logins, provider calls or activation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled and not multipart_commit_enabled and not multipart_committed_cleanup_enabled) then raise exception 'D2 multipart restricted runtime requires all twenty-three gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 multipart restricted runtime requires restricted roles and no operational login';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass,'tw_identity.attachment_reservations'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.approval_output_reservations'::regclass) and relrowsecurity)<>5 then raise exception 'D2 multipart restricted runtime requires private tables';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and t.tgtype=19 and t.tgfoid='tw_identity.guard_multipart_legacy()'::regprocedure and ((t.tgname='multipart_legacy_attempt_guard' and t.tgrelid='tw_identity.attachment_transfer_attempts'::regclass) or (t.tgname='multipart_legacy_applicant_guard' and t.tgrelid='tw_identity.attachment_reservations'::regclass) or (t.tgname='multipart_legacy_output_guard' and t.tgrelid='tw_identity.approval_output_reservations'::regclass)))<>3 then raise exception 'D2 multipart restricted runtime legacy guards invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 multipart restricted runtime pending part index invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 multipart restricted runtime reservation size boundary changed';end if;
 if not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='multipart_committed_cleanup_enabled' and is_nullable='NO' and data_type='boolean' and column_default='false') or not exists(select 1 from pg_constraint where conrelid='tw_identity.approval_output_reservations'::regclass and conname='output_multipart_release_shape' and convalidated) then raise exception 'D2 multipart restricted runtime new gate or output constraint invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart restricted runtime prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 multipart restricted runtime prerequisite cleanup allowlist invalid';end if;
 if (select count(*) from pg_proc where oid in ('tw_identity.multipart_begin_cleanup(uuid,uuid,text,text)'::regprocedure,'tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer)'::regprocedure,'tw_identity.multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)'::regprocedure,'tw_identity.multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)'::regprocedure,'tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,'tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,'tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,'tw_identity.multipart_recovery_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,'tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)'::regprocedure) and prosecdef and provolatile='v' and 'search_path=""'=any(proconfig) and prorettype='jsonb'::regtype)<>10 then raise exception 'D2 multipart restricted runtime prerequisite signatures invalid';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and (p.proname like 'service_multipart_%' or p.proname like 'worker_multipart_%' or p.proname='require_multipart_runtime_identity')) then raise exception 'D2 multipart restricted runtime objects already exist';end if;
end $guard$;

-- Authenticate the restricted TLS connection even when a provider response
-- arrives after actor revocation. No caller-supplied identity or role.
create function tw_identity.require_multipart_runtime_identity(p_worker boolean) returns void
language plpgsql security definer set search_path='' as $$
declare expected_login text; expected_role text; login_name text:=session_user;
begin
 if p_worker is null then raise exception 'Multipart runtime unavailable' using errcode='42501';end if;
 expected_login:=case when p_worker then 'tw_attachment_cleanup_login' else 'tw_attachment_api_login' end;
 expected_role:=case when p_worker then 'tw_attachment_cleanup' else 'tw_attachment_service' end;
 if login_name<>expected_login or current_setting('role',true) is distinct from expected_role
 or not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit))
 or not pg_catalog.pg_has_role(login_name,expected_role,'MEMBER')
 or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,expected_role) and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER'))
 or not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl)
 then raise exception 'Multipart runtime unavailable' using errcode='42501';end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace cross join (values(login_name),(expected_role)) a(name)
 where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')))
 then raise exception 'Multipart runtime unavailable' using errcode='42501';end if;
end $$;

create function tw_identity.worker_multipart_begin_cleanup(p_session uuid, p_destination uuid, p_fingerprint text, p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_multipart_runtime_identity(true);
 perform tw_identity.require_bound_storage_cleanup(p_destination,p_fingerprint,p_mode);
 return tw_identity.multipart_begin_cleanup(p_session,p_destination,p_fingerprint,p_mode);
end $$;
create function tw_identity.service_multipart_begin_work(p_submission uuid, p_draft uuid, p_res uuid, p_case_revision integer, p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_multipart_runtime_identity(false);
 if not tw_identity.attachment_runtime_preflight(array(select (m->>'destinationId')::uuid from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m)) then raise exception 'Multipart runtime unavailable' using errcode='42501';end if;
 return tw_identity.multipart_begin_work(p_submission,p_draft,p_res,p_case_revision,p_revision);
end $$;
create function tw_identity.service_multipart_commit_verified(p_submission uuid, p_draft uuid, p_res uuid, p_case_revision integer, p_revision integer, p_session uuid, p_attempt uuid, p_object uuid, p_destination uuid, p_fingerprint text, p_mode text, p_generation text, p_bytes bigint, p_sha256 text, p_expires_ms bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_multipart_runtime_identity(false);
 if not tw_identity.attachment_runtime_preflight(array(select (m->>'destinationId')::uuid from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m)) then raise exception 'Multipart runtime unavailable' using errcode='42501';end if;
 return tw_identity.multipart_commit_verified(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_generation,p_bytes,p_sha256,p_expires_ms);
end $$;
create function tw_identity.service_multipart_lookup_commit(p_submission uuid, p_draft uuid, p_res uuid, p_case_revision integer, p_revision integer, p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_multipart_runtime_identity(false);
 if not tw_identity.attachment_runtime_preflight(array(select (m->>'destinationId')::uuid from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m)) then raise exception 'Multipart runtime unavailable' using errcode='42501';end if;
 return tw_identity.multipart_lookup_commit(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session);
end $$;
create function tw_identity.worker_multipart_record_cleanup_absent(p_session uuid, p_key uuid, p_attempt uuid, p_object uuid, p_destination uuid, p_fingerprint text, p_mode text, p_provider text, p_kind text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_multipart_runtime_identity(true);
 perform tw_identity.require_bound_storage_cleanup(p_destination,p_fingerprint,p_mode);
 return tw_identity.multipart_record_cleanup_absent(p_session,p_key,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_provider,p_kind);
end $$;
create function tw_identity.service_multipart_record_evidence(p_session uuid, p_attempt uuid, p_object uuid, p_destination uuid, p_fingerprint text, p_mode text, p_kind text, p_provider text, p_part_attempt uuid, p_number integer, p_bytes bigint, p_sha1 text, p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_multipart_runtime_identity(false);
 if not coalesce(tw_identity.physical_binding_matches(p_destination,p_mode,p_fingerprint),false) then raise exception 'Multipart evidence binding mismatch' using errcode='42501';end if;
 return tw_identity.multipart_record_evidence(p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256);
end $$;
create function tw_identity.worker_multipart_record_recovered(p_session uuid, p_attempt uuid, p_object uuid, p_destination uuid, p_fingerprint text, p_mode text, p_kind text, p_provider text, p_part_attempt uuid, p_number integer, p_bytes bigint, p_sha1 text, p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_multipart_runtime_identity(true);
 perform tw_identity.require_bound_storage_cleanup(p_destination,p_fingerprint,p_mode);
 return tw_identity.multipart_record_recovered(p_session,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_kind,p_provider,p_part_attempt,p_number,p_bytes,p_sha1,p_sha256);
end $$;
create function tw_identity.worker_multipart_recovery_target(p_session uuid, p_destination uuid, p_fingerprint text, p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_multipart_runtime_identity(true);
 perform tw_identity.require_bound_storage_cleanup(p_destination,p_fingerprint,p_mode);
 return tw_identity.multipart_recovery_target(p_session,p_destination,p_fingerprint,p_mode);
end $$;
create function tw_identity.worker_multipart_release_capacity(p_session uuid, p_key uuid, p_attempt uuid, p_object uuid, p_destination uuid, p_fingerprint text, p_mode text, p_provider text, p_kind text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_multipart_runtime_identity(true);
 perform tw_identity.require_bound_storage_cleanup(p_destination,p_fingerprint,p_mode);
 return tw_identity.multipart_release_capacity(p_session,p_key,p_attempt,p_object,p_destination,p_fingerprint,p_mode,p_provider,p_kind);
end $$;
create function tw_identity.service_multipart_scoped_work(p_submission uuid, p_draft uuid, p_res uuid, p_case_revision integer, p_revision integer, p_session uuid, p_kind text, p_part integer, p_offset bigint, p_bytes bigint, p_sha1 text, p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_multipart_runtime_identity(false);
 if not tw_identity.attachment_runtime_preflight(array(select (m->>'destinationId')::uuid from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m)) then raise exception 'Multipart runtime unavailable' using errcode='42501';end if;
 return tw_identity.multipart_scoped_work(p_submission,p_draft,p_res,p_case_revision,p_revision,p_session,p_kind,p_part,p_offset,p_bytes,p_sha1,p_sha256);
end $$;

revoke all on function tw_identity.require_multipart_runtime_identity(boolean),
 tw_identity.service_multipart_begin_work(uuid,uuid,uuid,integer,integer),
 tw_identity.service_multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint),
 tw_identity.service_multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid),
 tw_identity.service_multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),
 tw_identity.service_multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),
 tw_identity.worker_multipart_begin_cleanup(uuid,uuid,text,text),
 tw_identity.worker_multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text),
 tw_identity.worker_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),
 tw_identity.worker_multipart_recovery_target(uuid,uuid,text,text),
 tw_identity.worker_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
do $guard$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.require_multipart_runtime_identity(boolean),tw_identity.service_multipart_begin_work(uuid,uuid,uuid,integer,integer),tw_identity.service_multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint),tw_identity.service_multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid),tw_identity.service_multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),tw_identity.service_multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text),tw_identity.worker_multipart_begin_cleanup(uuid,uuid,text,text),tw_identity.worker_multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text),tw_identity.worker_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),tw_identity.worker_multipart_recovery_target(uuid,uuid,text,text),tw_identity.worker_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) from service_role';
 end if;
end $guard$;
grant execute on function tw_identity.service_multipart_begin_work(uuid,uuid,uuid,integer,integer),
 tw_identity.service_multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint),
 tw_identity.service_multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid),
 tw_identity.service_multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),
 tw_identity.service_multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text) to tw_attachment_service;
grant execute on function tw_identity.worker_multipart_begin_cleanup(uuid,uuid,text,text),
 tw_identity.worker_multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text),
 tw_identity.worker_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text),
 tw_identity.worker_multipart_recovery_target(uuid,uuid,text,text),
 tw_identity.worker_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text) to tw_attachment_cleanup;
do $guard$
declare r text; f record;
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled and not multipart_sessions_enabled and not multipart_cleanup_enabled and not multipart_commit_enabled and not multipart_committed_cleanup_enabled) then raise exception 'D2 multipart restricted runtime requires all twenty-three gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 multipart restricted runtime requires restricted roles and no operational login';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.multipart_upload_sessions'::regclass,'tw_identity.multipart_upload_parts'::regclass,'tw_identity.attachment_reservations'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.approval_output_reservations'::regclass) and relrowsecurity)<>5 then raise exception 'D2 multipart restricted runtime requires private tables';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and t.tgtype=19 and t.tgfoid='tw_identity.guard_multipart_legacy()'::regprocedure and ((t.tgname='multipart_legacy_attempt_guard' and t.tgrelid='tw_identity.attachment_transfer_attempts'::regclass) or (t.tgname='multipart_legacy_applicant_guard' and t.tgrelid='tw_identity.attachment_reservations'::regclass) or (t.tgname='multipart_legacy_output_guard' and t.tgrelid='tw_identity.approval_output_reservations'::regclass)))<>3 then raise exception 'D2 multipart restricted runtime legacy guards invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.multipart_one_pending_part'::regclass and indisunique and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(confirmed_at IS NULL)') then raise exception 'D2 multipart restricted runtime pending part index invalid';end if;
 if (select count(*) from pg_constraint where convalidated and contype='c' and ((conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_reservations_expected_bytes_check') or (conrelid='tw_identity.approval_output_reservations'::regclass and conname='approval_output_reservations_expected_bytes_check')) and pg_get_constraintdef(oid)='CHECK (((expected_bytes >= 1) AND (expected_bytes <= 10485760)))')<>2 then raise exception 'D2 multipart restricted runtime reservation size boundary changed';end if;
 if not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='multipart_committed_cleanup_enabled' and is_nullable='NO' and data_type='boolean' and column_default='false') or not exists(select 1 from pg_constraint where conrelid='tw_identity.approval_output_reservations'::regclass and conname='output_multipart_release_shape' and convalidated) then raise exception 'D2 multipart restricted runtime new gate or output constraint invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>25 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.service_multipart_begin_work(uuid,uuid,uuid,integer,integer)'::regprocedure,'tw_identity.service_multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)'::regprocedure,'tw_identity.service_multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)'::regprocedure,'tw_identity.service_multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,'tw_identity.service_multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)'::regprocedure)) then raise exception 'D2 multipart restricted runtime prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>9 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.worker_multipart_begin_cleanup(uuid,uuid,text,text)'::regprocedure,'tw_identity.worker_multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,'tw_identity.worker_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,'tw_identity.worker_multipart_recovery_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.worker_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure)) then raise exception 'D2 multipart restricted runtime prerequisite cleanup allowlist invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'multipart_%' or p.proname in ('guard_multipart_legacy','require_multipart_ledger','attachment_cleanup_target','bound_output_cleanup_target')) loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 multipart restricted runtime public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 multipart restricted runtime function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart restricted runtime private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 multipart restricted runtime Auth relation boundary failed';end if;
 if (select count(*) from pg_proc where oid in ('tw_identity.require_multipart_runtime_identity(boolean)'::regprocedure,'tw_identity.service_multipart_begin_work(uuid,uuid,uuid,integer,integer)'::regprocedure,'tw_identity.service_multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)'::regprocedure,'tw_identity.service_multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)'::regprocedure,'tw_identity.service_multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,'tw_identity.service_multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)'::regprocedure,'tw_identity.worker_multipart_begin_cleanup(uuid,uuid,text,text)'::regprocedure,'tw_identity.worker_multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,'tw_identity.worker_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,'tw_identity.worker_multipart_recovery_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.worker_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure) and prosecdef and provolatile='v' and 'search_path=""'=any(proconfig))<>11 then raise exception 'D2 multipart restricted runtime wrapper metadata invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and (p.proname like 'service_multipart_%' or p.proname like 'worker_multipart_%' or p.proname='require_multipart_runtime_identity') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'Multipart runtime public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) and has_function_privilege(r,f.oid,'EXECUTE') is distinct from ((r='tw_attachment_service' and f.proname like 'service_multipart_%') or (r='tw_attachment_cleanup' and f.proname like 'worker_multipart_%')) then raise exception 'Multipart runtime unexpected grant: % %',r,f.proname;end if;
  end loop;
 end loop;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (p.proname like '%multipart_%' or p.proname='require_multipart_runtime_identity')) then raise exception 'Multipart public interface exposed';end if;
 -- Migration-owner calls cannot impersonate a restricted TLS runtime.
 begin perform tw_identity.require_multipart_runtime_identity(false);raise exception 'Owner accepted as transfer runtime';exception when insufficient_privilege then if SQLERRM<>'Multipart runtime unavailable' then raise;end if;end;
 begin perform tw_identity.require_multipart_runtime_identity(true);raise exception 'Owner accepted as cleanup runtime';exception when insufficient_privilege then if SQLERRM<>'Multipart runtime unavailable' then raise;end if;end;
end $guard$;
commit;
