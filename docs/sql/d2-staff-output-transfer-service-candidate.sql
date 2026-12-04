-- D2 restricted staff output transfer and cleanup candidate.
-- Reviewed for disabled deployment; no operational logins or activation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled) then raise exception 'D2 staff transfer requires all sixteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 staff transfer requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('require_staff_output_transfer','require_output_draft_scope','service_reserve_output_attachment','service_claim_output_attachment','service_record_output_stored','service_commit_verified_output','service_bound_output_cleanup_target','service_finish_bound_output_cleanup')) or exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name in ('staff_output_transfers_enabled','staff_output_cleanup_worker_enabled')) then raise exception 'D2 staff transfer objects already exist';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass) and relrowsecurity)<>4 then raise exception 'D2 staff transfer requires private output tables';end if;
 if not has_schema_privilege('tw_attachment_service','tw_identity','USAGE') or has_schema_privilege('tw_attachment_service','tw_identity','CREATE') or not has_schema_privilege('tw_attachment_cleanup','tw_identity','USAGE') or has_schema_privilege('tw_attachment_cleanup','tw_identity','CREATE') then raise exception 'D2 staff transfer schema privileges invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>16 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure)) then raise exception 'D2 staff transfer prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>2 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 staff transfer prerequisite worker allowlist invalid';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and ((t.tgname='freeze_released_draft' and t.tgrelid='tw_identity.approval_output_drafts'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=27) or (t.tgname='freeze_released_reservation' and t.tgrelid='tw_identity.approval_output_reservations'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=31) or (t.tgname='output_release_immutable' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_immutable()'::regprocedure and t.tgtype=27) or (t.tgname='validate_output_release_insert' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_insert()'::regprocedure and t.tgtype=7) or (t.tgname='approval_output_release_boundary' and t.tgrelid='tw_identity.data_case_workflow'::regclass and t.tgfoid='tw_identity.guard_approval_output_decision()'::regprocedure and t.tgtype=23) or (t.tgname='approval_output_rule_immutable' and t.tgrelid='tw_identity.approval_output_rule_versions'::regclass and t.tgfoid='tw_identity.guard_approval_output_rule()'::regprocedure and t.tgtype=31)))<>6 then raise exception 'D2 staff transfer release guards invalid';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column staff_output_transfers_enabled boolean not null default false;
alter table tw_identity.data_intake_gate add column staff_output_cleanup_worker_enabled boolean not null default false;

create function tw_identity.require_staff_output_transfer() returns void
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_staff_output_runtime();
 -- A cleanup worker must be available before admitting any new stored output.
 perform 1 from tw_identity.data_intake_gate where singleton and staff_output_transfers_enabled
 and staff_output_cleanup_worker_enabled and attachment_cleanup_enabled for share;
 if not found then raise exception 'Output transfer unavailable' using errcode='42501';end if;
end $$;

create function tw_identity.require_output_draft_scope(p_submission uuid,p_draft uuid) returns void
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from tw_identity.approval_output_drafts where id=p_draft and submission_id=p_submission) then
  raise exception 'Access denied' using errcode='42501';
 end if;
end $$;

create function tw_identity.service_reserve_output_attachment(p_submission uuid,p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_staff_output_transfer();
 perform tw_identity.require_output_draft_scope(p_submission,p_draft);
 return tw_identity.reserve_output_attachment(p_draft,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
end $$;

create function tw_identity.service_claim_output_attachment(p_submission uuid,p_draft uuid,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_staff_output_transfer();
 perform tw_identity.require_output_draft_scope(p_submission,p_draft);
 return tw_identity.claim_output_attachment(p_draft,p_res,p_revision);
end $$;

-- A known provider write must be recorded even after actor revocation, runtime
-- flag disablement or manifest removal. This function cannot claim, allocate,
-- commit or release anything. Only the dedicated restricted TLS API login may
-- record an already-claimed exact reservation/attempt/object generation.
create function tw_identity.service_record_output_stored(p_submission uuid,p_draft uuid,p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns void
language plpgsql security definer set search_path='' as $$
declare login_name text:=session_user;
begin
 if login_name<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service'
 or not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit))
 or not pg_catalog.pg_has_role(login_name,'tw_attachment_service','MEMBER')
 or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_service') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER'))
 or not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl)
 or exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f')
 and (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 or pg_catalog.has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 or pg_catalog.has_any_column_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')
 or pg_catalog.has_any_column_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then
  raise exception 'Access denied' using errcode='42501';
 end if;
 perform tw_identity.require_output_draft_scope(p_submission,p_draft);
 if not exists(select 1 from tw_identity.approval_output_reservations where id=p_res and draft_id=p_draft and attempt_id=p_attempt and object_id=p_object and released_at is null) then
  raise exception 'Access denied' using errcode='42501';
 end if;
 perform tw_identity.record_output_stored(p_res,p_attempt,p_object,p_generation);
end $$;

create function tw_identity.service_commit_verified_output(p_submission uuid,p_draft uuid,p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_staff_output_transfer();
 perform tw_identity.require_output_draft_scope(p_submission,p_draft);
 return tw_identity.commit_verified_output(p_draft,p_res,p_attempt,p_revision,p_object,p_generation,p_bytes,p_sha256,p_mime);
end $$;

-- Cleanup remains independent of new intake and transfer gates, to avoid
-- stranding capacity. Underlying binding/worker login/TLS checks are unchanged.
create function tw_identity.service_bound_output_cleanup_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and staff_output_cleanup_worker_enabled for share;
 if not found then raise exception 'Output cleanup unavailable' using errcode='42501';end if;
 return tw_identity.bound_output_cleanup_target(p_res,p_destination,p_fingerprint,p_mode);
end $$;
create function tw_identity.service_finish_bound_output_cleanup(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from tw_identity.data_intake_gate where singleton and staff_output_cleanup_worker_enabled for share;
 if not found then raise exception 'Output cleanup unavailable' using errcode='42501';end if;
 perform tw_identity.finish_bound_output_cleanup(p_res,p_key,p_object,p_generation,p_destination,p_fingerprint,p_mode);
end $$;

revoke all on function tw_identity.require_staff_output_transfer(),tw_identity.require_output_draft_scope(uuid,uuid),tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer),tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text),tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text),tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text),tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
grant execute on function tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer),tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text),tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) to tw_attachment_service;
grant execute on function tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text),tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text) to tw_attachment_cleanup;
-- Keep underlying operations private; restricted transfer and cleanup roles are disjoint.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.require_staff_output_transfer(),tw_identity.require_output_draft_scope(uuid,uuid),tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer),tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text),tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text),tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text),tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.oid in ('tw_identity.require_staff_output_transfer()'::regprocedure,'tw_identity.require_output_draft_scope(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure) and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='require_output_draft_scope' and p.provolatile='s') or (p.proname<>'require_output_draft_scope' and p.provolatile='v')))<>8 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('require_staff_output_transfer','require_output_draft_scope','service_reserve_output_attachment','service_claim_output_attachment','service_record_output_stored','service_commit_verified_output','service_bound_output_cleanup_target','service_finish_bound_output_cleanup')) then raise exception 'D2 staff transfer function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_staff_output_transfer','require_output_draft_scope','service_reserve_output_attachment','service_claim_output_attachment','service_record_output_stored','service_commit_verified_output','service_bound_output_cleanup_target','service_finish_bound_output_cleanup','reserve_output_attachment','claim_output_attachment','record_output_stored','commit_verified_output','bound_output_cleanup_target','finish_bound_output_cleanup','require_staff_output_runtime','require_bound_storage_cleanup','output_transfer_context') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 staff transfer public ACL exposed: %',f.proname;end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') is distinct from ((r='tw_attachment_service' and f.oid in ('tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) or (r='tw_attachment_cleanup' and f.oid in ('tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure))) then raise exception 'D2 staff transfer function permission invalid: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 staff transfer relation/column boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 staff transfer auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 staff transfer service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 staff transfer cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled) then raise exception 'D2 staff transfer requires all eighteen gates disabled';end if;
 if (select count(*) from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name in ('staff_output_transfers_enabled','staff_output_cleanup_worker_enabled') and data_type='boolean' and is_nullable='NO' and column_default='false')<>2 then raise exception 'D2 staff transfer gate defaults invalid';end if;
 -- Migration-owner tests only; real service/worker login and TLS integration remain pending.
 begin
  perform tw_identity.service_reserve_output_attachment(null,null,1,null,null,1,'application/pdf',repeat('0',64));
  raise exception 'D2 staff transfer negative check failed';
 exception when insufficient_privilege then
  if SQLERRM<>'Staff output unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.service_claim_output_attachment(null,null,null,1);
  raise exception 'D2 staff transfer negative check failed';
 exception when insufficient_privilege then
  if SQLERRM<>'Staff output unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.service_commit_verified_output(null,null,null,null,1,null,'test',1,repeat('0',64),'application/pdf');
  raise exception 'D2 staff transfer negative check failed';
 exception when insufficient_privilege then
  if SQLERRM<>'Staff output unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.service_record_output_stored(null,null,null,null,null,'test');
  raise exception 'D2 staff transfer negative check failed';
 exception when insufficient_privilege then
  if SQLERRM<>'Access denied' then raise;end if;
 end;
 begin
  perform tw_identity.service_bound_output_cleanup_target(null,null,repeat('0',64),'talaworks_managed');
  raise exception 'D2 staff transfer negative check failed';
 exception when insufficient_privilege then
  if SQLERRM<>'Output cleanup unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.service_finish_bound_output_cleanup(null,null,null,'test',null,repeat('0',64),'talaworks_managed');
  raise exception 'D2 staff transfer negative check failed';
 exception when insufficient_privilege then
  if SQLERRM<>'Output cleanup unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.require_output_draft_scope(null,null);
  raise exception 'D2 staff transfer negative check failed';
 exception when insufficient_privilege then
  if SQLERRM<>'Access denied' then raise;end if;
 end;
end $guard$;
commit;
