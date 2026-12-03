begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where byos_cleanup_worker_enabled) then raise exception 'Unexpected worker activation';end if;
 if has_function_privilege('tw_attachment_cleanup','tw_identity.attachment_cleanup_target(uuid)','EXECUTE') or has_function_privilege('tw_attachment_cleanup','tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text)','EXECUTE') or has_function_privilege('authenticated','tw_identity.bound_byos_cleanup_target(uuid,uuid,text)','EXECUTE') or has_function_privilege('tw_attachment_service','tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text)','EXECUTE') or not has_function_privilege('tw_attachment_cleanup','tw_identity.bound_byos_cleanup_target(uuid,uuid,text)','EXECUTE') or not has_function_privilege('tw_attachment_cleanup','tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text)','EXECUTE') then raise exception 'Cleanup grant boundary failed';end if;
 begin perform tw_identity.bound_byos_cleanup_target('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',repeat('a',64));raise exception 'Fixture admin bypassed worker identity';exception when insufficient_privilege then null;end;
end $$;
do $$begin
 if tw_identity.destination_accepts_new_files('20000000-0000-4000-8000-000000000001') or tw_identity.configured_destination_accepts_new_files('20000000-0000-4000-8000-000000000001') then raise exception 'Unknown destination accepted';end if;
 if has_function_privilege('authenticated','tw_identity.destination_accepts_new_files(uuid)','EXECUTE') then raise exception 'Private readiness predicate exposed';end if;
end $$;
rollback;
