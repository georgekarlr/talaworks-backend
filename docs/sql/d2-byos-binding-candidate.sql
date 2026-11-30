-- After D2.9. Operator-owned registry binding candidate, no BYOS activation.
begin;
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
 if exists(select 1 from tw_identity.byos_destination_bindings where destination_id=old.id) and
 (new.id,new.org_id,new.group_id,new.mode) is distinct from (old.id,old.org_id,old.group_id,old.mode) then raise exception 'BYOS destination scope is immutable' using errcode='42501';end if;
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
commit;
