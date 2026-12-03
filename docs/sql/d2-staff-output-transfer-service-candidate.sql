-- D2 restricted staff output transfer and cleanup candidate.
-- Apply only to a disposable database until separately reviewed.
begin;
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
commit;
