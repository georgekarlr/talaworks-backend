begin;
do $$begin
 if exists(select 1 from pg_catalog.pg_roles r where r.rolname in ('anon','authenticated','tw_attachment_service','tw_attachment_cleanup') and has_function_privilege(r.rolname,'tw_identity.service_output_command(uuid,jsonb)','EXECUTE')) then raise exception 'Output command privilege boundary failed';end if;
end $$;
rollback;
