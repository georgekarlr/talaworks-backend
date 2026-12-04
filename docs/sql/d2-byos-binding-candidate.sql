-- After D2.9. Operator-owned registry binding candidate, no BYOS activation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled) then raise exception 'D2 BYOS requires all eight existing gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 then raise exception 'D2 BYOS requires restricted attachment roles';end if;
 if to_regclass('tw_identity.byos_destination_bindings') is not null or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('guard_byos_binding','guard_byos_destination','guard_byos_registration')) then raise exception 'D2 BYOS objects already exist';end if;
 if exists(select 1 from tw_identity.attachment_destinations where mode='byos' and (enabled or verified_at is not null)) then raise exception 'Existing enabled or verified BYOS destination requires separate reconciliation';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column byos_enabled boolean not null default false;
create table tw_identity.byos_destination_bindings(
 destination_id uuid primary key references tw_identity.attachment_destinations(id) on delete restrict,
 provider text not null check(provider='b2_native_v4'),
 fingerprint text not null check(fingerprint ~ '^[a-f0-9]{64}$'),
 bound_at timestamptz not null default now()
);
alter table tw_identity.byos_destination_bindings enable row level security;
revoke all on tw_identity.byos_destination_bindings from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- A binding may never be reassigned or removed by an application role. Operator must
-- create a new destination and rule version for a new physical namespace.
create function tw_identity.guard_byos_binding() returns trigger
language plpgsql set search_path='' as $$
begin
 if tg_op<>'INSERT' then raise exception 'BYOS binding is immutable' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=new.destination_id and mode='byos' and not enabled for update;
 if not found then raise exception 'Bind only a disabled BYOS destination' using errcode='42501';end if;
 return new;
end $$;
create trigger byos_binding_immutable before insert or update or delete on tw_identity.byos_destination_bindings for each row execute function tw_identity.guard_byos_binding();
-- Prevent changing mode or tenant scope under a pinned destination ID.
create function tw_identity.guard_byos_destination() returns trigger
language plpgsql set search_path='' as $$
begin
 if new.mode='byos' and new.enabled and not exists(select 1 from tw_identity.byos_destination_bindings where destination_id=new.id) then raise exception 'BYOS destination must be bound before enablement' using errcode='42501';end if;
 if (new.id,new.org_id,new.group_id,new.mode) is distinct from (old.id,old.org_id,old.group_id,old.mode) then raise exception 'Destination scope is immutable' using errcode='42501';end if;
 return new;
end $$;
create trigger byos_destination_scope_immutable before update on tw_identity.attachment_destinations for each row execute function tw_identity.guard_byos_destination();
revoke all on function tw_identity.guard_byos_binding(),tw_identity.guard_byos_destination() from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Newly registered BYOS destinations must begin disabled. Existing managed registration is unchanged.
create function tw_identity.guard_byos_registration() returns trigger
language plpgsql set search_path='' as $$
begin
 if new.mode='byos' and (new.enabled or new.verified_at is not null) then raise exception 'Register BYOS disabled and unverified' using errcode='42501';end if;
 return new;
end $$;
create trigger byos_registration_disabled before insert on tw_identity.attachment_destinations for each row execute function tw_identity.guard_byos_registration();
revoke all on function tw_identity.guard_byos_registration() from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- No registry RPC, credential columns, enable command or grant. Existing managed-only
-- runtime/transfer/file lifecycle/download checks are intentionally unchanged.
-- Keep registry and trigger functions operator-only.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.byos_destination_bindings from service_role';
  execute 'revoke all on function tw_identity.guard_byos_binding(),tw_identity.guard_byos_destination(),tw_identity.guard_byos_registration() from service_role';
 end if;
 if not exists(select 1 from pg_class where oid='tw_identity.byos_destination_bindings'::regclass and relkind='r' and relrowsecurity) then raise exception 'D2 BYOS registry RLS missing';end if;
 if (select count(*) from pg_constraint where conrelid='tw_identity.byos_destination_bindings'::regclass and convalidated)<>4 then raise exception 'D2 BYOS registry constraints invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('guard_byos_binding','guard_byos_destination','guard_byos_registration') and not p.prosecdef and p.prorettype='trigger'::regtype)<>3 then raise exception 'D2 BYOS trigger function inventory invalid';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and ((t.tgname='byos_binding_immutable' and t.tgrelid='tw_identity.byos_destination_bindings'::regclass and t.tgfoid='tw_identity.guard_byos_binding()'::regprocedure and t.tgtype=31) or (t.tgname='byos_destination_scope_immutable' and t.tgrelid='tw_identity.attachment_destinations'::regclass and t.tgfoid='tw_identity.guard_byos_destination()'::regprocedure and t.tgtype=19) or (t.tgname='byos_registration_disabled' and t.tgrelid='tw_identity.attachment_destinations'::regclass and t.tgfoid='tw_identity.guard_byos_registration()'::regprocedure and t.tgtype=7)))<>3 then raise exception 'D2 BYOS trigger binding invalid';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if has_any_column_privilege(r,'tw_identity.byos_destination_bindings','SELECT,INSERT,UPDATE,REFERENCES') then raise exception 'D2 BYOS registry column privileges exposed: %',r;end if;
   for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('guard_byos_binding','guard_byos_destination','guard_byos_registration') loop
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 BYOS trigger function exposed: % %',r,f.proname;end if;
   end loop;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 BYOS relation boundary failed: %',r;end if;
  end if;
 end loop;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE')) is distinct from array['attachment_runtime_preflight','commit_verified_attachment','record_attachment_stored','service_attachment_read_target','service_claim_attachment','service_file_command','service_file_control','service_file_create','service_file_form','service_open_file_intake','service_reserve_attachment'] then raise exception 'D2 BYOS service allowlist invalid';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE')) is distinct from array['attachment_cleanup_target','finish_attachment_cleanup'] then raise exception 'D2 BYOS cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled) then raise exception 'D2 BYOS requires all nine gates disabled';end if;
 if exists(select 1 from tw_identity.byos_destination_bindings) then raise exception 'D2 BYOS registry must start empty';end if;
end $guard$;
commit;
