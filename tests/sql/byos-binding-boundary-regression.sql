begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where byos_enabled) then raise exception 'Unexpected BYOS activation';end if;
 if exists(select 1 from pg_catalog.pg_roles r where r.rolname in ('anon','authenticated','tw_attachment_service','tw_attachment_cleanup') and has_table_privilege(r.rolname,'tw_identity.byos_destination_bindings','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'BYOS registry privilege boundary failed';end if;
 if not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relname='byos_destination_bindings' and c.relrowsecurity) then raise exception 'Missing BYOS RLS';end if;
end $$;
rollback;
