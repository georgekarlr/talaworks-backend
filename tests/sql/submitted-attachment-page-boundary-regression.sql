-- Run after d2-submitted-attachment-page-candidate.sql on an isolated database.
-- Privilege/gate regression only; positive scoped pagination fixture still required.
begin;
do $$
declare role_name text;
begin
 foreach role_name in array array['anon','authenticated','tw_attachment_service','tw_attachment_cleanup'] loop
  if has_function_privilege(role_name,'tw_identity.submitted_attachment_page(uuid,uuid,integer)','EXECUTE') then
   raise exception 'Private page privilege boundary failed for %',role_name;
  end if;
 end loop;
 if exists(select 1 from tw_identity.data_intake_gate where attachment_downloads_enabled) then
  raise exception 'Unexpected download activation';
 end if;
 begin
  perform tw_identity.submitted_attachment_page('00000000-0000-4000-8000-000000000001',null,20);
  raise exception 'Disabled page unexpectedly accessible';
 exception when insufficient_privilege then null;
 end;
end $$;
rollback;
