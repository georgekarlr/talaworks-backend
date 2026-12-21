-- Disposable-only cleanup authorization candidate. No live cleanup.
begin;
do $$begin if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;end $$;
-- Preserve dedicated TLS login checks and common cleanup gates/binding checks.
-- The HTTP branch authenticates only the original cleanup machine context.
create or replace function tw_identity.require_bound_storage_cleanup(p_destination uuid,p_fingerprint text,p_mode text) returns void
language plpgsql security definer set search_path='' as $$
declare login_name text:=session_user;
begin
 if login_name='authenticator' and current_setting('role',true)='tw_attachment_http_cleanup' then
  if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 else
 if login_name<>'tw_attachment_cleanup_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_cleanup' then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit))
 or not pg_catalog.pg_has_role(login_name,'tw_attachment_cleanup','MEMBER')
 or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_cleanup') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER'))
 or not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_cleanup',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 end if;
 -- Keep cleanup separately enabled after intake is disabled to avoid stranding existing capacity.
 perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled and ((p_mode='byos' and byos_cleanup_worker_enabled) or (p_mode='talaworks_managed' and managed_cleanup_worker_enabled)) for share;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if p_destination is null or p_fingerprint is null or p_fingerprint !~ '^[a-f0-9]{64}$' or not tw_identity.physical_binding_matches(p_destination,p_mode,p_fingerprint) then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
end $$;
grant execute on function tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.cleanup_applicant_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.bound_storage_cleanup_target(p_res,p_destination,p_fingerprint,p_mode);
end $f$;
create function public.tw_attachment_http_cleanup_applicant_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.cleanup_applicant_target(p_res,p_destination,p_fingerprint,p_mode) $f$;
alter function tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text),public.tw_attachment_http_cleanup_applicant_target(uuid,uuid,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text),public.tw_attachment_http_cleanup_applicant_target(uuid,uuid,text,text) to tw_attachment_http_cleanup;
grant execute on function tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.cleanup_applicant_finish(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns boolean
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 perform tw_identity.finish_bound_storage_cleanup(p_res,p_key,p_object,p_generation,p_destination,p_fingerprint,p_mode);
 return true;
end $f$;
create function public.tw_attachment_http_cleanup_applicant_finish(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.cleanup_applicant_finish(p_res,p_key,p_object,p_generation,p_destination,p_fingerprint,p_mode) $f$;
alter function tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text),public.tw_attachment_http_cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text),public.tw_attachment_http_cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text) to tw_attachment_http_cleanup;
grant execute on function tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.cleanup_output_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 return tw_identity.service_bound_output_cleanup_target(p_res,p_destination,p_fingerprint,p_mode);
end $f$;
create function public.tw_attachment_http_cleanup_output_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.cleanup_output_target(p_res,p_destination,p_fingerprint,p_mode) $f$;
alter function tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text),public.tw_attachment_http_cleanup_output_target(uuid,uuid,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text),public.tw_attachment_http_cleanup_output_target(uuid,uuid,text,text) to tw_attachment_http_cleanup;
grant execute on function tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text) to tw_attachment_http_owner;
create function tw_attachment_http_private.cleanup_output_finish(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns boolean
language plpgsql security definer set search_path='' as $f$
begin
 if tw_attachment_http_private.machine_ok('cleanup') is distinct from true then raise exception 'Cleanup denied' using errcode='42501';end if;
 perform tw_identity.service_finish_bound_output_cleanup(p_res,p_key,p_object,p_generation,p_destination,p_fingerprint,p_mode);
 return true;
end $f$;
create function public.tw_attachment_http_cleanup_output_finish(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns boolean
language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.cleanup_output_finish(p_res,p_key,p_object,p_generation,p_destination,p_fingerprint,p_mode) $f$;
alter function tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text) owner to tw_attachment_http_owner;
revoke all on function tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text),public.tw_attachment_http_cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text) from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
grant execute on function tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text),public.tw_attachment_http_cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text) to tw_attachment_http_cleanup;
commit;
