begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where managed_cleanup_worker_enabled or byos_cleanup_worker_enabled) then raise exception 'Unexpected activation';end if;
 if has_table_privilege('authenticated','tw_identity.managed_destination_bindings','SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('tw_attachment_cleanup','tw_identity.managed_destination_bindings','SELECT,INSERT,UPDATE,DELETE') or has_function_privilege('tw_attachment_cleanup','tw_identity.bound_byos_cleanup_target(uuid,uuid,text)','EXECUTE') or has_function_privilege('tw_attachment_service','tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)','EXECUTE') or not has_function_privilege('tw_attachment_cleanup','tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)','EXECUTE') then raise exception 'Unified binding privilege boundary failed';end if;
 if tw_identity.physical_binding_matches('10000000-0000-4000-8000-000000000001','talaworks_managed',repeat('a',64)) then raise exception 'Unknown managed destination accepted';end if;
end $$;
rollback;
