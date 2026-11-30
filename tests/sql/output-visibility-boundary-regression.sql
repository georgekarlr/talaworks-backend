begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where approval_output_downloads_enabled) then raise exception 'Unexpected activation';end if;
 if exists(select 1 from pg_catalog.pg_roles r where r.rolname in ('anon','authenticated','tw_attachment_service','tw_attachment_cleanup') and (has_function_privilege(r.rolname,'tw_identity.released_output_rows(uuid)','EXECUTE') or has_function_privilege(r.rolname,'tw_identity.service_output_read_target(uuid,uuid)','EXECUTE') or has_function_privilege(r.rolname,'tw_identity.staff_output_status(uuid)','EXECUTE') or has_function_privilege(r.rolname,'tw_identity.released_output_list(uuid)','EXECUTE'))) then raise exception 'Output read privilege boundary failed';end if;
 if exists(select 1 from tw_identity.released_output_rows('10000000-0000-4000-8000-000000000001')) then raise exception 'Unknown submission exposed';end if;
end $$;
rollback;
