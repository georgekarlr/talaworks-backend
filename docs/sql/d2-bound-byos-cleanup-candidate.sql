-- D2.12 after mixed runtime. No login creation, gate activation or provider operation.
begin;
alter table tw_identity.data_intake_gate add column byos_cleanup_worker_enabled boolean not null default false;
-- Retire unbound cleanup access. Existing internal functions are called only by
-- checked wrappers. Managed cleanup needs a physical binding of its own first.
revoke execute on function tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) from tw_attachment_cleanup,tw_attachment_service,authenticated,anon,public;
create function tw_identity.require_bound_byos_cleanup(p_destination uuid,p_fingerprint text) returns void
language plpgsql security definer set search_path='' as $$
declare login_name text:=session_user;
begin
 if login_name<>'tw_attachment_cleanup_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_cleanup' then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit))
 or not pg_catalog.pg_has_role(login_name,'tw_attachment_cleanup','MEMBER')
 or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_cleanup') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER'))
 or not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_cleanup',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 -- Keep cleanup separately enabled after intake is disabled to avoid stranding existing capacity.
 perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled and byos_cleanup_worker_enabled for share;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if p_destination is null or p_fingerprint is null or p_fingerprint !~ '^[a-f0-9]{64}$' or not exists(
 select 1 from tw_identity.byos_destination_bindings b join tw_identity.attachment_destinations d on d.id=b.destination_id
 where b.destination_id=p_destination and b.provider='b2_native_v4' and b.fingerprint=p_fingerprint and d.mode='byos') then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
end $$;
create function tw_identity.bound_byos_cleanup_target(p_res uuid,p_destination uuid,p_fingerprint text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare target jsonb;
begin
 perform tw_identity.require_bound_byos_cleanup(p_destination,p_fingerprint);
 target:=tw_identity.attachment_cleanup_target(p_res);
 if (target->>'destinationId')::uuid is distinct from p_destination then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
 return target;
end $$;
create function tw_identity.finish_bound_byos_cleanup(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_bound_byos_cleanup(p_destination,p_fingerprint);
 if p_generation is null or not exists(select 1 from tw_identity.attachment_reservations where id=p_res and destination_id=p_destination and cleanup_requested_at is not null) then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
 -- The internal completion rechecks exact cleanup key, object ID, generation,
 -- pending draft and original lock order. Binding and destination scope are immutable.
 perform tw_identity.finish_attachment_cleanup(p_res,p_key,p_object,p_generation);
end $$;
revoke all on function tw_identity.require_bound_byos_cleanup(uuid,text),tw_identity.bound_byos_cleanup_target(uuid,uuid,text),tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
grant execute on function tw_identity.bound_byos_cleanup_target(uuid,uuid,text),tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text) to tw_attachment_cleanup;
commit;
