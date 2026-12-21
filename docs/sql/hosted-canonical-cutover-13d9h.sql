-- 13D9H: inert cutover draft, not an executable migration.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $interlock$ begin
 raise exception '13D9H draft: require actual deployment admission, machine issuance, full effective ACL and old credential exclusion before activation';
end $interlock$;

-- Exact external legacy mutation inventory derived from the existing
-- machine RPC maps. Retain ordinary reservation/read/domain RPCs. Include
-- cleanup targets: old cleanup cannot access v2 reservations.
-- Use catalog identity argument lists rather than guessed signatures.
-- Do not revoke owners or internal functions used by the future v2 wrappers.
do $cutover$
declare f record; role_name text; wanted text; seen integer;
begin
 foreach wanted in array array[
   'tw_attachment_http_claim',
   'tw_attachment_http_cleanup_applicant_finish',
   'tw_attachment_http_cleanup_applicant_target',
   'tw_attachment_http_cleanup_output_finish',
   'tw_attachment_http_cleanup_output_target',
   'tw_attachment_http_commit_verified',
   'tw_attachment_http_multipart_begin',
   'tw_attachment_http_multipart_cleanup_absent',
   'tw_attachment_http_multipart_cleanup_begin',
   'tw_attachment_http_multipart_commit',
   'tw_attachment_http_multipart_lookup',
   'tw_attachment_http_multipart_record',
   'tw_attachment_http_multipart_record_recovered',
   'tw_attachment_http_multipart_recovery_target',
   'tw_attachment_http_multipart_release_capacity',
   'tw_attachment_http_multipart_work',
   'tw_attachment_http_output_claim',
   'tw_attachment_http_output_commit_verified',
   'tw_attachment_http_output_record_stored',
   'tw_attachment_http_record_stored',
   'tw_attachment_http_staff_multipart_begin',
   'tw_attachment_http_staff_multipart_commit',
   'tw_attachment_http_staff_multipart_lookup',
   'tw_attachment_http_staff_multipart_record',
   'tw_attachment_http_staff_multipart_work'
 ] loop
  select count(*) into seen from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname=wanted;
  if seen<>1 then raise exception 'Legacy public mutation inventory changed';end if;
 end loop;
 for f in select n.nspname,p.proname,pg_catalog.pg_get_function_identity_arguments(p.oid) args,p.oid
  from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
  where (n.nspname='public' and p.proname=any(array[
   'tw_attachment_http_claim',
   'tw_attachment_http_cleanup_applicant_finish',
   'tw_attachment_http_cleanup_applicant_target',
   'tw_attachment_http_cleanup_output_finish',
   'tw_attachment_http_cleanup_output_target',
   'tw_attachment_http_commit_verified',
   'tw_attachment_http_multipart_begin',
   'tw_attachment_http_multipart_cleanup_absent',
   'tw_attachment_http_multipart_cleanup_begin',
   'tw_attachment_http_multipart_commit',
   'tw_attachment_http_multipart_lookup',
   'tw_attachment_http_multipart_record',
   'tw_attachment_http_multipart_record_recovered',
   'tw_attachment_http_multipart_recovery_target',
   'tw_attachment_http_multipart_release_capacity',
   'tw_attachment_http_multipart_work',
   'tw_attachment_http_output_claim',
   'tw_attachment_http_output_commit_verified',
   'tw_attachment_http_output_record_stored',
   'tw_attachment_http_record_stored',
   'tw_attachment_http_staff_multipart_begin',
   'tw_attachment_http_staff_multipart_commit',
   'tw_attachment_http_staff_multipart_lookup',
   'tw_attachment_http_staff_multipart_record',
   'tw_attachment_http_staff_multipart_work'
  ])) or (n.nspname='tw_attachment_http_private' and p.proname=any(array[
   'claim',
   'cleanup_applicant_finish',
   'cleanup_applicant_target',
   'cleanup_output_finish',
   'cleanup_output_target',
   'commit_verified',
   'multipart_begin',
   'multipart_cleanup_absent',
   'multipart_cleanup_begin',
   'multipart_commit',
   'multipart_lookup',
   'multipart_record',
   'multipart_record_recovered',
   'multipart_recovery_target',
   'multipart_release_capacity',
   'multipart_work',
   'output_claim',
   'output_commit_verified',
   'output_record_stored',
   'record_stored',
   'staff_multipart_begin',
   'staff_multipart_commit',
   'staff_multipart_lookup',
   'staff_multipart_record',
   'staff_multipart_work'
  ]))
 loop
  execute format('revoke all on function %I.%I(%s) from public',f.nspname,f.proname,f.args);
  foreach role_name in array array['anon','authenticated','service_role','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_service','tw_attachment_cleanup','tw_attachment_api_login','tw_attachment_cleanup_login'] loop
   if exists(select 1 from pg_catalog.pg_roles where rolname=role_name) then
    execute format('revoke all on function %I.%I(%s) from %I',f.nspname,f.proname,f.args,role_name);
    if pg_catalog.has_function_privilege(role_name,f.oid,'EXECUTE') then raise exception 'Legacy execution still effective';end if;
   end if;
  end loop;
 end loop;
end $cutover$;

-- Block the old direct SQL login path as a separate requirement, including
-- connections already open and role inheritance. This draft does not
-- terminate sessions or change passwords/login roles. Disable/revoke all
-- legacy credentials and older Worker versions before running reviewed
-- cutover. No grant to v2 roles until exact ownership/ACL review.
-- Private legacy cleanup helpers remain callable by the dedicated future
-- recovery owner only as internal implementation; remove alternate access
-- paths, including old lower-level SECURITY DEFINER entrypoints.
-- Existing historical claimed/stored work requires explicit disposition,
-- not a new reservation or fabricated observation.
-- Unconditional interlock, no grants or activation.
rollback;
