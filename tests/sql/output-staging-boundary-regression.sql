begin;
do $$begin
 if exists(select 1 from tw_identity.data_intake_gate where approval_output_enabled) then raise exception 'Unexpected output activation';end if;
 if exists(select 1 from pg_catalog.pg_roles r where r.rolname in ('anon','authenticated','tw_attachment_service','tw_attachment_cleanup') and
 (has_table_privilege(r.rolname,'tw_identity.approval_output_drafts','SELECT,INSERT,UPDATE,DELETE') or has_table_privilege(r.rolname,'tw_identity.approval_output_reservations','SELECT,INSERT,UPDATE,DELETE') or has_function_privilege(r.rolname,'tw_identity.reserve_output_attachment(uuid,integer,uuid,uuid,bigint,text,text)','EXECUTE') or has_function_privilege(r.rolname,'tw_identity.commit_verified_output(uuid,uuid,uuid,integer,uuid,text,bigint,text,text)','EXECUTE'))) then raise exception 'Output staging privilege boundary failed';end if;
 if tw_identity.destination_charged_bytes('10000000-0000-4000-8000-000000000001')<>0 then raise exception 'Unexpected charge';end if;
end $$;
rollback;
