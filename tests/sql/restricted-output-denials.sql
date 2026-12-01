-- Only invoked inside the private disposable TLS transaction with SET LOCAL ROLE.
-- Exact permission errors are required, not merely business-rule rejection.
do $$
declare
  dst uuid:='60000000-0000-4000-8000-000000000001';
  s uuid:='80000000-0000-4000-8000-000000000002';
  d uuid:='a0000000-0000-4000-8000-000000000001';
  slot uuid:='70000000-0000-4000-8000-000000000002';
  r uuid:=current_setting('tw.test_output_reservation')::uuid;
  obj uuid:=current_setting('tw.test_output_object')::uuid;
  attempt uuid:=current_setting('tw.test_output_attempt')::uuid;
  att uuid:=current_setting('tw.test_output_attachment')::uuid;
  key uuid:='92000000-0000-4000-8000-000000000001';
  fp text:=repeat('a',64);
  fn text; relation text; statement text; denied text; oid_value oid;
  entry record;
begin
 if not ((session_user='tw_attachment_api_login' and current_user='tw_attachment_service') or
         (session_user='tw_attachment_cleanup_login' and current_user='tw_attachment_cleanup')) then
  raise exception 'Unexpected restricted output test identity';
 end if;
 -- Every private output function must exist, and neither the current role nor
 -- its login may execute it. Also cover browser roles and direct table privileges.
 foreach fn in array array[
  'validate_approval_output_slots','guard_approval_output_rule','guard_approval_output_decision',
  'destination_charged_bytes','output_case_context','create_output_draft','output_draft_context',
  'reserve_output_attachment','output_transfer_context','claim_output_attachment','record_output_stored',
  'commit_verified_output','cancel_unclaimed_output','lock_output_draft','guard_released_output',
  'guard_output_release_immutable','mark_output_for_cleanup','request_output_cleanup',
  'bound_output_cleanup_target','finish_bound_output_cleanup','take_over_output_draft',
  'output_ready_for_release','guard_output_release_insert','approve_and_release_output',
  'released_output_scope','released_output_rows','released_output_list','service_output_read_target',
  'staff_output_status','service_output_command'
 ] loop
  select p.oid into strict oid_value from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
    where n.nspname='tw_identity' and p.proname=fn;
  if exists(select 1 from unnest(array[session_user::text,current_user::text,'anon','authenticated']) as role_name
    where pg_catalog.has_function_privilege(role_name,oid_value,'EXECUTE')) then
   raise exception 'Unexpected output execute privilege: %',fn;
  end if;
 end loop;
 foreach relation in array array['approval_output_rule_versions','approval_output_drafts','approval_output_reservations','approval_output_releases'] loop
  select c.oid into strict oid_value from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
    where n.nspname='tw_identity' and c.relname=relation;
  if exists(select 1 from unnest(array[session_user::text,current_user::text,'anon','authenticated']) as role_name
    where pg_catalog.has_table_privilege(role_name,oid_value,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
       or pg_catalog.has_any_column_privilege(role_name,oid_value,'SELECT,INSERT,UPDATE,REFERENCES')) then
   raise exception 'Unexpected output relation privilege: %',relation;
  end if;
  begin
   execute format('select 1 from tw_identity.%I limit 1',relation);
   raise exception 'Direct output relation read accepted: %',relation;
  exception when insufficient_privilege then
   get stacked diagnostics denied=message_text;
   if denied is distinct from 'permission denied for table '||relation then raise exception 'Unexpected relation denial: %',denied;end if;
  end;
 end loop;
 -- Exercise all future HTTP/worker boundaries with real fixture identifiers.
 -- These must fail on EXECUTE permission before function body/state checks.
 for entry in select * from (values
  ('staff_output_status',format('select tw_identity.staff_output_status(%L::uuid)',s)),
  ('service_output_command',format('select tw_identity.service_output_command(%L::uuid,%L::jsonb)',s,'{"kind":"create","caseRevision":1}')),
  ('reserve_output_attachment',format('select tw_identity.reserve_output_attachment(%L::uuid,1,%L::uuid,%L::uuid,600::bigint,%L::text,%L::text)',d,slot,key,'application/pdf',repeat('b',64))),
  ('claim_output_attachment',format('select tw_identity.claim_output_attachment(%L::uuid,%L::uuid,1)',d,r)),
  ('record_output_stored',format('select tw_identity.record_output_stored(%L::uuid,%L::uuid,%L::uuid,%L::text)',r,attempt,obj,'fixture-race-generation')),
  ('commit_verified_output',format('select tw_identity.commit_verified_output(%L::uuid,%L::uuid,%L::uuid,1,%L::uuid,%L::text,600::bigint,%L::text,%L::text)',d,r,attempt,obj,'fixture-race-generation',repeat('b',64),'application/pdf')),
  ('released_output_list',format('select tw_identity.released_output_list(%L::uuid)',s)),
  ('service_output_read_target',format('select tw_identity.service_output_read_target(%L::uuid,%L::uuid)',s,att)),
  ('bound_output_cleanup_target',format('select tw_identity.bound_output_cleanup_target(%L::uuid,%L::uuid,%L::text,%L::text)',r,dst,fp,'talaworks_managed')),
  ('finish_bound_output_cleanup',format('select tw_identity.finish_bound_output_cleanup(%L::uuid,%L::uuid,%L::uuid,%L::text,%L::uuid,%L::text,%L::text)',r,key,obj,'fixture-race-generation',dst,fp,'talaworks_managed'))
 ) as q(name,sql_text) loop
  begin
   execute entry.sql_text;
   raise exception 'Private output operation accepted: %',entry.name;
  exception when insufficient_privilege then
   get stacked diagnostics denied=message_text;
   if denied is distinct from 'permission denied for function '||entry.name then raise exception 'Unexpected function denial: %',denied;end if;
  end;
 end loop;
end $$;
