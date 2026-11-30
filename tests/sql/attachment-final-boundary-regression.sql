-- After all D2.6 candidates. Checks defaults and privileges; not an integration test.
begin;
do $$ begin
 if exists(select 1 from tw_identity.data_intake_gate where enabled or processing_enabled or attachment_planning_enabled or attachment_reservations_enabled or attachment_transfers_enabled or attachment_cleanup_enabled or file_lifecycle_enabled or attachment_downloads_enabled) then raise exception 'Unexpected feature activation';end if;
 if has_function_privilege('authenticated','tw_identity.file_create_draft(uuid,uuid,integer,uuid)','EXECUTE') or
 has_function_privilege('authenticated','tw_identity.file_draft_command(uuid,integer,text,jsonb)','EXECUTE') or
 has_function_privilege('authenticated','tw_identity.service_attachment_read_target(uuid,uuid)','EXECUTE') or
 has_function_privilege('anon','public.tw_d2_submitted_attachments(uuid)','EXECUTE') or
 has_function_privilege('tw_attachment_service','tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text)','EXECUTE') or
 has_function_privilege('tw_attachment_cleanup','tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)','EXECUTE') or
 not has_function_privilege('tw_attachment_cleanup','tw_identity.attachment_cleanup_target(uuid)','EXECUTE') or
 not has_function_privilege('tw_attachment_cleanup','tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text)','EXECUTE') then raise exception 'Final privilege boundary failed';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
 where n.nspname='tw_identity' and c.relkind='r' and c.relname in ('attachment_destinations','group_attachment_plans','attachment_rule_versions','attachment_reservations','attachment_transfer_attempts','committed_attachments')
 and (not c.relrowsecurity or has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('tw_attachment_cleanup',c.oid,'SELECT,INSERT,UPDATE,DELETE') or has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE'))) then raise exception 'Private attachment table boundary failed';end if;
end $$;
rollback;
