-- D2.13 after bound BYOS worker. Candidate only. No live gate, login or provider operations.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled) then raise exception 'D2 managed binding requires all ten gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 managed binding requires restricted roles and no operational login';end if;
 if not exists(select 1 from pg_class where oid='tw_identity.byos_destination_bindings'::regclass and relrowsecurity) or (select count(*) from pg_trigger where not tgisinternal and tgenabled='O' and ((tgname='byos_binding_immutable' and tgrelid='tw_identity.byos_destination_bindings'::regclass) or (tgname in ('byos_destination_scope_immutable','byos_registration_disabled') and tgrelid='tw_identity.attachment_destinations'::regclass)))<>3 then raise exception 'D2 managed binding registry guards missing';end if;
 if to_regclass('tw_identity.managed_destination_bindings') is not null or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('guard_managed_binding','physical_binding_matches','require_bound_storage_cleanup','bound_storage_cleanup_target','finish_bound_storage_cleanup')) then raise exception 'D2 managed binding objects already exist';end if;
 if exists(select 1 from tw_identity.attachment_destinations d where d.mode='talaworks_managed' and (d.enabled or d.verified_at is not null or exists(select 1 from tw_identity.attachment_reservations r where r.destination_id=d.id))) then raise exception 'Existing managed destination requires explicit reconciliation';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column managed_cleanup_worker_enabled boolean not null default false;
create table tw_identity.managed_destination_bindings(
 destination_id uuid primary key references tw_identity.attachment_destinations(id) on delete restrict,
 provider text not null check(provider='b2_native_v4'),
 fingerprint text not null check(fingerprint ~ '^[a-f0-9]{64}$'),
 bound_at timestamptz not null default now()
);
alter table tw_identity.managed_destination_bindings enable row level security;
revoke all on tw_identity.managed_destination_bindings from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create function tw_identity.guard_managed_binding() returns trigger language plpgsql set search_path='' as $$
begin
 if tg_op<>'INSERT' then raise exception 'Managed binding is immutable' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=new.destination_id and mode='talaworks_managed' and not enabled for update;
 if not found then raise exception 'Bind only a disabled managed destination' using errcode='42501';end if;
 -- Do not guess the physical location of any historical or in-flight object.
 if exists(select 1 from tw_identity.attachment_reservations where destination_id=new.destination_id) then raise exception 'Historical storage needs explicit reconciliation' using errcode='42501';end if;
 return new;
end $$;
create trigger managed_binding_immutable before insert or update or delete on tw_identity.managed_destination_bindings for each row execute function tw_identity.guard_managed_binding();
create or replace function tw_identity.guard_byos_registration() returns trigger language plpgsql set search_path='' as $$
begin
 if new.enabled or new.verified_at is not null then raise exception 'Register disabled and unverified' using errcode='42501';end if;
 return new;
end $$;
create or replace function tw_identity.guard_byos_destination() returns trigger language plpgsql set search_path='' as $$
begin
 if (new.id,new.org_id,new.group_id,new.mode) is distinct from (old.id,old.org_id,old.group_id,old.mode) then raise exception 'Destination scope is immutable' using errcode='42501';end if;
 if new.enabled and ((new.mode='byos' and not exists(select 1 from tw_identity.byos_destination_bindings where destination_id=new.id)) or (new.mode='talaworks_managed' and not exists(select 1 from tw_identity.managed_destination_bindings where destination_id=new.id))) then raise exception 'Bind destination before enablement' using errcode='42501';end if;
 return new;
end $$;
create function tw_identity.physical_binding_matches(p_id uuid,p_mode text,p_fingerprint text) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.attachment_destinations d where d.id=p_id and d.mode=p_mode and
 ((p_mode='byos' and exists(select 1 from tw_identity.byos_destination_bindings b where b.destination_id=d.id and b.provider='b2_native_v4' and b.fingerprint=p_fingerprint))
 or (p_mode='talaworks_managed' and exists(select 1 from tw_identity.managed_destination_bindings b where b.destination_id=d.id and b.provider='b2_native_v4' and b.fingerprint=p_fingerprint))))
$$;
create or replace function tw_identity.runtime_destination_registered(p_id uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.attachment_destinations d where d.id=p_id and d.enabled and d.verified_at is not null and
 ((d.mode='talaworks_managed' and exists(select 1 from tw_identity.managed_destination_bindings b where b.destination_id=d.id))
 or (d.mode='byos' and exists(select 1 from tw_identity.data_intake_gate where singleton and byos_enabled) and exists(select 1 from tw_identity.byos_destination_bindings b where b.destination_id=d.id))))
$$;
create or replace function tw_identity.runtime_destination_configured(p_id uuid) returns boolean language sql stable security definer set search_path='' as $$
 select tw_identity.runtime_destination_registered(p_id) and exists(
 select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m
 where m->>'destinationId'=p_id::text and tw_identity.physical_binding_matches(p_id,m->>'mode',m->>'fingerprint'))
$$;
create or replace function tw_identity.attachment_bind_runtime(p_manifest jsonb) returns boolean
language plpgsql security definer set search_path='' as $$
declare ids uuid[]; item jsonb;
begin
 perform set_config('tw.runtime_destinations','[]',true);
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then return false;end if;
 if p_manifest is null or jsonb_typeof(p_manifest)<>'array' then return false;end if;
 if jsonb_array_length(p_manifest) not between 1 and 32 then return false;end if;
 for item in select value from jsonb_array_elements(p_manifest) loop
  if jsonb_typeof(item)<>'object' then return false;end if;
  if (select array_agg(k order by k) from jsonb_object_keys(item) k) is distinct from array['destinationId','fingerprint','mode'] or
   jsonb_typeof(item->'destinationId') is distinct from 'string' or (item->>'destinationId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
   (item->>'mode' not in ('talaworks_managed','byos')) is not false or
   (jsonb_typeof(item->'fingerprint') is distinct from 'string' or (item->>'fingerprint') !~ '^[a-f0-9]{64}$') then return false;end if;
 end loop;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) m;
 if cardinality(ids)<>(select count(distinct x) from unnest(ids) x) then return false;end if;
 perform set_config('tw.runtime_destinations',p_manifest::text,true);
 if not tw_identity.attachment_runtime_preflight(ids) then
  perform set_config('tw.runtime_destinations','[]',true);
  return false;
 end if;
 return true;
end $$;
create function tw_identity.require_bound_storage_cleanup(p_destination uuid,p_fingerprint text,p_mode text) returns void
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
 perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled and ((p_mode='byos' and byos_cleanup_worker_enabled) or (p_mode='talaworks_managed' and managed_cleanup_worker_enabled)) for share;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if p_destination is null or p_fingerprint is null or p_fingerprint !~ '^[a-f0-9]{64}$' or not tw_identity.physical_binding_matches(p_destination,p_mode,p_fingerprint) then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
end $$;
create function tw_identity.bound_storage_cleanup_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare target jsonb;
begin
 perform tw_identity.require_bound_storage_cleanup(p_destination,p_fingerprint,p_mode);
 target:=tw_identity.attachment_cleanup_target(p_res);
 if (target->>'destinationId')::uuid is distinct from p_destination then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
 return target;
end $$;
create function tw_identity.finish_bound_storage_cleanup(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_bound_storage_cleanup(p_destination,p_fingerprint,p_mode);
 if p_generation is null or not exists(select 1 from tw_identity.attachment_reservations where id=p_res and destination_id=p_destination and cleanup_requested_at is not null) then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
 -- The internal completion rechecks exact cleanup key, object ID, generation,
 -- pending draft and original lock order. Binding and destination scope are immutable.
 perform tw_identity.finish_attachment_cleanup(p_res,p_key,p_object,p_generation);
end $$;
create or replace function tw_identity.destination_accepts_new_files(p_destination uuid) returns boolean language sql stable security definer set search_path='' as $$
 select tw_identity.runtime_destination_registered(p_destination) and exists(
 select 1 from tw_identity.attachment_destinations d cross join tw_identity.data_intake_gate g
 where d.id=p_destination and g.singleton and g.attachment_cleanup_enabled and g.file_lifecycle_enabled
 and ((d.mode='byos' and g.byos_cleanup_worker_enabled) or (d.mode='talaworks_managed' and g.managed_cleanup_worker_enabled)))
$$;
revoke all on function tw_identity.guard_managed_binding(),tw_identity.physical_binding_matches(uuid,text,text),tw_identity.require_bound_storage_cleanup(uuid,text,text),tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text),tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
revoke execute on function tw_identity.bound_byos_cleanup_target(uuid,uuid,text),tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text) from tw_attachment_cleanup;
grant execute on function tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text),tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text) to tw_attachment_cleanup;
-- Keep registry and retired worker commands private.
revoke all on function tw_identity.guard_managed_binding(),tw_identity.guard_byos_registration(),tw_identity.guard_byos_destination(),tw_identity.physical_binding_matches(uuid,text,text),tw_identity.runtime_destination_registered(uuid),tw_identity.runtime_destination_configured(uuid),tw_identity.attachment_bind_runtime(jsonb),tw_identity.require_bound_storage_cleanup(uuid,text,text),tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text),tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text),tw_identity.destination_accepts_new_files(uuid),tw_identity.bound_byos_cleanup_target(uuid,uuid,text),tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text),tw_identity.require_bound_byos_cleanup(uuid,text),tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) from public,anon,authenticated;
do $guard$
declare r text; f record; service_allowed boolean; cleanup_allowed boolean;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.managed_destination_bindings from service_role';
  execute 'revoke all on function tw_identity.guard_managed_binding(),tw_identity.guard_byos_registration(),tw_identity.guard_byos_destination(),tw_identity.physical_binding_matches(uuid,text,text),tw_identity.runtime_destination_registered(uuid),tw_identity.runtime_destination_configured(uuid),tw_identity.attachment_bind_runtime(jsonb),tw_identity.require_bound_storage_cleanup(uuid,text,text),tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text),tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text),tw_identity.destination_accepts_new_files(uuid),tw_identity.bound_byos_cleanup_target(uuid,uuid,text),tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text),tw_identity.require_bound_byos_cleanup(uuid,text),tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) from service_role';
 end if;
 if not exists(select 1 from pg_class where oid='tw_identity.managed_destination_bindings'::regclass and relkind='r' and relrowsecurity) then raise exception 'D2 managed registry RLS missing';end if;
 if (select count(*) from pg_constraint where conrelid='tw_identity.managed_destination_bindings'::regclass and convalidated)<>4 then raise exception 'D2 managed registry constraints invalid';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and ((t.tgname='managed_binding_immutable' and t.tgrelid='tw_identity.managed_destination_bindings'::regclass and t.tgfoid='tw_identity.guard_managed_binding()'::regprocedure and t.tgtype=31) or (t.tgname='byos_binding_immutable' and t.tgrelid='tw_identity.byos_destination_bindings'::regclass and t.tgfoid='tw_identity.guard_byos_binding()'::regprocedure and t.tgtype=31) or (t.tgname='byos_destination_scope_immutable' and t.tgrelid='tw_identity.attachment_destinations'::regclass and t.tgfoid='tw_identity.guard_byos_destination()'::regprocedure and t.tgtype=19) or (t.tgname='byos_registration_disabled' and t.tgrelid='tw_identity.attachment_destinations'::regclass and t.tgfoid='tw_identity.guard_byos_registration()'::regprocedure and t.tgtype=7)))<>4 then raise exception 'D2 managed registry trigger binding invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('guard_managed_binding','guard_byos_registration','guard_byos_destination','physical_binding_matches','runtime_destination_registered','runtime_destination_configured','attachment_bind_runtime','require_bound_storage_cleanup','bound_storage_cleanup_target','finish_bound_storage_cleanup','destination_accepts_new_files','bound_byos_cleanup_target','finish_bound_byos_cleanup','require_bound_byos_cleanup','attachment_cleanup_target','finish_attachment_cleanup'))<>16 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('guard_managed_binding','physical_binding_matches','require_bound_storage_cleanup','bound_storage_cleanup_target','finish_bound_storage_cleanup')) then raise exception 'D2 managed binding function inventory invalid';end if;
 for f in select p.oid,p.proname,p.prosecdef from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('guard_managed_binding','guard_byos_registration','guard_byos_destination','physical_binding_matches','runtime_destination_registered','runtime_destination_configured','attachment_bind_runtime','require_bound_storage_cleanup','bound_storage_cleanup_target','finish_bound_storage_cleanup','destination_accepts_new_files','bound_byos_cleanup_target','finish_bound_byos_cleanup','require_bound_byos_cleanup','attachment_cleanup_target','finish_attachment_cleanup') loop
  service_allowed:=f.proname='attachment_bind_runtime';
  cleanup_allowed:=f.proname in ('bound_storage_cleanup_target','finish_bound_storage_cleanup');
  if f.prosecdef<>(f.proname not in ('guard_managed_binding','guard_byos_registration','guard_byos_destination')) or has_function_privilege('anon',f.oid,'EXECUTE') or has_function_privilege('authenticated',f.oid,'EXECUTE') or has_function_privilege('tw_attachment_service',f.oid,'EXECUTE')<>service_allowed or has_function_privilege('tw_attachment_cleanup',f.oid,'EXECUTE')<>cleanup_allowed then raise exception 'D2 managed binding function boundary failed: %',f.proname;end if;
  if exists(select 1 from pg_roles where rolname='service_role') then
   if has_function_privilege('service_role',f.oid,'EXECUTE') then raise exception 'D2 managed binding service_role boundary failed: %',f.proname;end if;
  end if;
 end loop;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE')) is distinct from array['attachment_bind_runtime','attachment_runtime_preflight','commit_verified_attachment','record_attachment_stored','service_attachment_read_target','service_claim_attachment','service_file_command','service_file_control','service_file_create','service_file_form','service_open_file_intake','service_reserve_attachment'] then raise exception 'D2 managed binding service allowlist invalid';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE')) is distinct from array['bound_storage_cleanup_target','finish_bound_storage_cleanup'] then raise exception 'D2 managed binding worker allowlist invalid';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if has_any_column_privilege(r,'tw_identity.managed_destination_bindings','SELECT,INSERT,UPDATE,REFERENCES') or has_any_column_privilege(r,'tw_identity.byos_destination_bindings','SELECT,INSERT,UPDATE,REFERENCES') then raise exception 'D2 binding registry column access exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 managed binding relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 managed binding auth relation boundary failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled) then raise exception 'D2 managed binding requires all eleven gates disabled';end if;
 if exists(select 1 from tw_identity.managed_destination_bindings) then raise exception 'D2 managed registry must start empty';end if;
 if tw_identity.physical_binding_matches(null::uuid,'talaworks_managed',null::text) is distinct from false or tw_identity.physical_binding_matches(null::uuid,'byos',null::text) is distinct from false or tw_identity.runtime_destination_registered(null::uuid) is distinct from false or tw_identity.runtime_destination_configured(null::uuid) is distinct from false or tw_identity.destination_accepts_new_files(null::uuid) is distinct from false or tw_identity.attachment_bind_runtime('[]'::jsonb) is distinct from false then raise exception 'D2 managed binding must deny unconfigured access';end if;
 begin
  perform tw_identity.require_bound_storage_cleanup(null::uuid,null::text,'talaworks_managed');
  raise exception 'D2 managed binding must deny unconfigured worker';
 exception when insufficient_privilege then null;
 end;
end $guard$;
commit;
