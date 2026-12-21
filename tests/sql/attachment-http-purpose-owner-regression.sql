-- Disposable fixture owner isolation. Catalog checks and actual role-denial
-- checks; existing domain/token-hook regressions then exercise positive paths.
\set ON_ERROR_STOP on
begin;
do $t$
declare r text; f regprocedure; x record; want text;
begin
 if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;
 foreach r in array array['tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'] loop
  if not exists(select 1 from pg_roles where rolname=r and not(rolcanlogin or rolinherit or rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls)) then raise exception 'Owner attributes %',r;end if;
  if exists(select 1 from pg_roles m where m.rolname in ('authenticator','anon','authenticated','tw_attachment_http_transfer','tw_attachment_http_cleanup') and pg_has_role(m.oid,r,'MEMBER')) then raise exception 'Owner membership %',r;end if;
 end loop;
 foreach f in array array[
 'tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text)'::regprocedure,
 'tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,
 'tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text)'::regprocedure,
 'tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,
 'tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text)'::regprocedure,
 'tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,
 'tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text)'::regprocedure,
 'tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,
 'tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure
 ] loop
  if (select proowner from pg_proc where oid=f)<>(select oid from pg_roles where rolname='tw_attachment_http_cleanup_owner') then raise exception 'Cleanup function owner %',f;end if;
  if has_function_privilege('tw_attachment_http_owner',f,'EXECUTE') then raise exception 'Transfer owner cleanup wrapper grant %',f;end if;
 end loop;
 foreach f in array array[
 'tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,
 'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,
 'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,
 'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,
 'tw_identity.multipart_begin_cleanup(uuid,uuid,text,text)'::regprocedure,
 'tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure,
 'tw_identity.multipart_recovery_target(uuid,uuid,text,text)'::regprocedure,
 'tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)'::regprocedure,
 'tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)'::regprocedure
 ] loop
  foreach r in array array['tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'] loop
   if has_function_privilege(r,f,'EXECUTE') is distinct from (r='tw_attachment_http_cleanup_owner') then raise exception 'Cleanup canonical ACL % %',r,f;end if;
  end loop;
 end loop;
 -- All existing private candidate functions must have an expected owner.
 for x in select p.oid,p.proname,p.prosecdef,pg_get_userbyid(p.proowner) as owner from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_attachment_http_private' loop
  want:=case when x.proname in ('machine_ok','machine_claims_ok') then 'tw_attachment_http_guard_owner' when x.proname='issue_machine_claims' then 'tw_attachment_http_hook_owner' when x.proname in ('cleanup_applicant_target','cleanup_applicant_finish','cleanup_output_target','cleanup_output_finish','multipart_cleanup_begin','multipart_cleanup_absent','multipart_recovery_target','multipart_record_recovered','multipart_release_capacity') then 'tw_attachment_http_cleanup_owner' else 'tw_attachment_http_owner' end;
  if x.owner<>want then raise exception 'Unexpected private owner %',x.proname;end if;
 end loop;
 foreach r in array array['tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'] loop
  if has_function_privilege(r,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)','EXECUTE') or has_function_privilege(r,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)','EXECUTE') or has_function_privilege(r,'tw_identity.multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)','EXECUTE') then raise exception 'Non-transfer canonical grant %',r;end if;
 end loop;
 foreach r in array array['tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'] loop
  if has_any_column_privilege(r,'tw_identity.attachment_reservations','SELECT,INSERT,UPDATE,REFERENCES') or has_any_column_privilege(r,'tw_identity.multipart_upload_sessions','SELECT,INSERT,UPDATE,REFERENCES') then raise exception 'Unnecessary storage columns %',r;end if;
 end loop;
 if has_any_column_privilege('tw_attachment_http_cleanup_owner','tw_attachment_http_private.registry','SELECT,INSERT,UPDATE,REFERENCES') or has_any_column_privilege('tw_attachment_http_hook_owner','auth.sessions','SELECT,INSERT,UPDATE,REFERENCES') then raise exception 'Unexpected identity data grants';end if;
 if has_function_privilege('tw_attachment_http_cleanup_owner','tw_attachment_http_private.machine_claims_ok(text,jsonb)','EXECUTE') or has_function_privilege('tw_attachment_http_hook_owner','tw_attachment_http_private.machine_ok(text)','EXECUTE') or has_function_privilege('tw_attachment_http_owner','tw_attachment_http_private.issue_machine_claims(jsonb)','EXECUTE') then raise exception 'Unexpected shared helper grants';end if;
end $t$;
set local role tw_attachment_http_owner;
do $$begin
 begin perform tw_identity.bound_storage_cleanup_target(null,null,null,null);raise exception 'Transfer owner entered cleanup';exception when insufficient_privilege then null;end;
end $$;
reset role;
set local role tw_attachment_http_cleanup_owner;
do $$begin
 begin perform tw_identity.service_reserve_attachment(null,null,null,null,null,null,null);raise exception 'Cleanup owner entered transfer';exception when insufficient_privilege then null;end;
end $$;
reset role;
rollback;
select 'PURPOSE-SEPARATED MACHINE OWNERS FIXTURE PASSED' as result;
