begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where file_lifecycle_enabled) then raise exception 'Unexpected file lifecycle activation';end if;
 if has_function_privilege('authenticated','tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])','EXECUTE') or has_function_privilege('anon','tw_identity.service_file_form(uuid,uuid,uuid[])','EXECUTE') or has_function_privilege('authenticated','tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])','EXECUTE') or has_function_privilege('tw_attachment_cleanup','tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])','EXECUTE') or not has_function_privilege('tw_attachment_service','tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])','EXECUTE') then raise exception 'File lifecycle boundary failed';end if;
end $$;
rollback;
