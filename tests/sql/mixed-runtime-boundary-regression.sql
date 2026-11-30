begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where byos_enabled or file_lifecycle_enabled) then raise exception 'Unexpected activation';end if;
 if has_function_privilege('authenticated','tw_identity.attachment_bind_runtime(jsonb)','EXECUTE') or has_function_privilege('anon','tw_identity.runtime_destination_configured(uuid)','EXECUTE') or has_function_privilege('tw_attachment_cleanup','tw_identity.attachment_bind_runtime(jsonb)','EXECUTE') or not has_function_privilege('tw_attachment_service','tw_identity.attachment_bind_runtime(jsonb)','EXECUTE') then raise exception 'Manifest privilege boundary failed';end if;
 if tw_identity.attachment_bind_runtime('[]'::jsonb) then raise exception 'Fixture admin bypassed manifest';end if;
 if tw_identity.runtime_destination_configured('00000000-0000-4000-8000-000000000001') then raise exception 'Unknown destination accepted';end if;
end $$;
rollback;
