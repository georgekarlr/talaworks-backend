begin;
do $$begin
 if has_function_privilege('authenticated','tw_identity.attachment_runtime_preflight(uuid[])','EXECUTE') or has_function_privilege('anon','tw_identity.attachment_runtime_preflight(uuid[])','EXECUTE') or has_function_privilege('tw_attachment_cleanup','tw_identity.attachment_runtime_preflight(uuid[])','EXECUTE') or not has_function_privilege('tw_attachment_service','tw_identity.attachment_runtime_preflight(uuid[])','EXECUTE') then raise exception 'Preflight privilege boundary failed';end if;
 if tw_identity.attachment_runtime_preflight(array['00000000-0000-4000-8000-000000000001'::uuid]) then raise exception 'Fixture admin bypassed preflight';end if;
end $$;
rollback;
