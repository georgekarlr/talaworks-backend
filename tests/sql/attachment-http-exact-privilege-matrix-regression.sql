-- Disposable exact signature privilege matrix. Independent fixed expectation
-- derived from reviewed fixture GRANT statements, not from installed ACLs.
-- No live project or provider calls. Canonical transitive grants and actual
-- hosted JWT/SQL request context remain separate acceptance requirements.
\set ON_ERROR_STOP on
begin;
do $$begin
 if current_database()<>'talaworks_attachment_http_fixture' then raise exception 'Disposable fixture only';end if;
end $$;
create temp table machine_expected(sig text primary key,owner_name text,allowed text[],definer boolean) on commit drop;
insert into machine_expected values
 ('public.tw_attachment_http_reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_claim(uuid,uuid,uuid,jsonb,uuid,integer)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_read_target(uuid,uuid,uuid,jsonb,uuid)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_transfer_probe()',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_cleanup_probe()',null,array['tw_attachment_http_cleanup']::text[],false),
 ('public.tw_attachment_http_cleanup_applicant_target(uuid,uuid,text,text)',null,array['tw_attachment_http_cleanup']::text[],false),
 ('public.tw_attachment_http_cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text)',null,array['tw_attachment_http_cleanup']::text[],false),
 ('public.tw_attachment_http_cleanup_output_target(uuid,uuid,text,text)',null,array['tw_attachment_http_cleanup']::text[],false),
 ('public.tw_attachment_http_cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text)',null,array['tw_attachment_http_cleanup']::text[],false),
 ('public.tw_attachment_http_file_control(uuid,uuid,jsonb,uuid,uuid)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_file_open(uuid,uuid,jsonb,uuid,uuid,integer)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_file_form(uuid,uuid,jsonb,uuid,uuid)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_multipart_cleanup_begin(uuid,uuid,text,text)',null,array['tw_attachment_http_cleanup']::text[],false),
 ('public.tw_attachment_http_multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)',null,array['tw_attachment_http_cleanup']::text[],false),
 ('public.tw_attachment_http_multipart_recovery_target(uuid,uuid,text,text)',null,array['tw_attachment_http_cleanup']::text[],false),
 ('public.tw_attachment_http_multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)',null,array['tw_attachment_http_cleanup']::text[],false),
 ('public.tw_attachment_http_multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)',null,array['tw_attachment_http_cleanup']::text[],false),
 ('public.tw_attachment_http_output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_released_output_page(uuid,uuid,jsonb,uuid,uuid,integer)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_released_output_target(uuid,uuid,jsonb,uuid,uuid)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)',null,array['tw_attachment_http_transfer']::text[],false),
 ('public.tw_attachment_http_staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)',null,array['tw_attachment_http_transfer']::text[],false),
 ('tw_attachment_http_private.reserve(uuid,uuid,uuid,jsonb,integer,uuid,uuid,bigint,text,text)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.claim(uuid,uuid,uuid,jsonb,uuid,integer)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.record_stored(uuid,jsonb,uuid,uuid,uuid,uuid,text)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.commit_verified(uuid,uuid,uuid,jsonb,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.read_target(uuid,uuid,uuid,jsonb,uuid)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.cleanup_applicant_target(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner',array['tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner']::text[],true),
 ('tw_attachment_http_private.cleanup_applicant_finish(uuid,uuid,uuid,text,uuid,text,text)','tw_attachment_http_cleanup_owner',array['tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner']::text[],true),
 ('tw_attachment_http_private.cleanup_output_target(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner',array['tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner']::text[],true),
 ('tw_attachment_http_private.cleanup_output_finish(uuid,uuid,uuid,text,uuid,text,text)','tw_attachment_http_cleanup_owner',array['tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner']::text[],true),
 ('tw_attachment_http_private.file_control(uuid,uuid,jsonb,uuid,uuid)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.file_open(uuid,uuid,jsonb,uuid,uuid,integer)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.file_form(uuid,uuid,jsonb,uuid,uuid)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.file_create(uuid,uuid,jsonb,uuid,uuid,integer,uuid)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.file_command(uuid,uuid,jsonb,uuid,integer,text,jsonb)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.multipart_cleanup_begin(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner',array['tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner']::text[],true),
 ('tw_attachment_http_private.multipart_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)','tw_attachment_http_cleanup_owner',array['tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner']::text[],true),
 ('tw_attachment_http_private.multipart_recovery_target(uuid,uuid,text,text)','tw_attachment_http_cleanup_owner',array['tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner']::text[],true),
 ('tw_attachment_http_private.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_http_cleanup_owner',array['tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner']::text[],true),
 ('tw_attachment_http_private.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)','tw_attachment_http_cleanup_owner',array['tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner']::text[],true),
 ('tw_attachment_http_private.output_reserve(uuid,uuid,jsonb,uuid,uuid,integer,uuid,uuid,bigint,text,text)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.output_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.output_commit_verified(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.output_record_stored(jsonb,uuid,uuid,uuid,uuid,uuid,uuid,text)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.released_output_page(uuid,uuid,jsonb,uuid,uuid,integer)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.released_output_target(uuid,uuid,jsonb,uuid,uuid)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.staff_multipart_begin(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.staff_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.staff_multipart_record(jsonb,uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.staff_multipart_lookup(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.staff_multipart_commit(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.staff_output_page(uuid,uuid,jsonb,uuid,integer,integer,boolean,uuid,integer)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.staff_output_command(uuid,uuid,jsonb,uuid,integer,jsonb)','tw_attachment_http_owner',array['tw_attachment_http_transfer','tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.machine_ok(text)','tw_attachment_http_guard_owner',array['tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner']::text[],true),
 ('tw_attachment_http_private.machine_claims_ok(text,jsonb)','tw_attachment_http_guard_owner',array['tw_attachment_http_owner','tw_attachment_http_guard_owner']::text[],true),
 ('tw_attachment_http_private.issue_machine_claims(jsonb)','tw_attachment_http_hook_owner',array['tw_attachment_http_hook_owner','supabase_auth_admin']::text[],true),
 ('tw_attachment_http_private.bind_manifest(jsonb,boolean)','tw_attachment_http_owner',array['tw_attachment_http_owner']::text[],false),
 ('tw_attachment_http_private.bind_actor(uuid,uuid)','tw_attachment_http_owner',array['tw_attachment_http_owner']::text[],false),
 ('tw_attachment_http_private.require_reservation(uuid,uuid,uuid,uuid)','tw_attachment_http_owner',array['tw_attachment_http_owner']::text[],false),
 ('tw_attachment_http_private.lifecycle_preflight(uuid[])','tw_attachment_http_owner',array['tw_attachment_http_owner']::text[],true),
 ('tw_attachment_http_private.require_output_reservation(uuid,uuid,uuid,uuid,uuid,uuid)','tw_attachment_http_owner',array['tw_attachment_http_owner']::text[],false),
 ('auth.jwt()',null,null,null),
 ('tw_identity.attachment_http_claims_match(text,text,text,jsonb,uuid,uuid,boolean,boolean,boolean,bigint)',null,array['tw_attachment_http_guard_owner']::text[],false),
 ('tw_identity.actor()',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.runtime_destination_configured(uuid)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.physical_binding_matches(uuid,text,text)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_claim_attachment(uuid,uuid,integer)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.record_attachment_stored(uuid,uuid,uuid,text)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_attachment_read_target(uuid,uuid)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)',null,array['tw_attachment_http_cleanup_owner']::text[],null),
 ('tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)',null,array['tw_attachment_http_cleanup_owner']::text[],null),
 ('tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)',null,array['tw_attachment_http_cleanup_owner']::text[],null),
 ('tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)',null,array['tw_attachment_http_cleanup_owner']::text[],null),
 ('tw_identity.service_file_control(uuid,uuid,uuid[])',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_file_form(uuid,uuid,uuid[])',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.multipart_begin_work(uuid,uuid,uuid,integer,integer)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.multipart_scoped_work(uuid,uuid,uuid,integer,integer,uuid,text,integer,bigint,bigint,text,text)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.multipart_record_evidence(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.multipart_lookup_commit(uuid,uuid,uuid,integer,integer,uuid)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.multipart_commit_verified(uuid,uuid,uuid,integer,integer,uuid,uuid,uuid,uuid,text,text,text,bigint,text,bigint)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.multipart_begin_cleanup(uuid,uuid,text,text)',null,array['tw_attachment_http_cleanup_owner']::text[],null),
 ('tw_identity.multipart_record_cleanup_absent(uuid,uuid,uuid,uuid,uuid,text,text,text,text)',null,array['tw_attachment_http_cleanup_owner']::text[],null),
 ('tw_identity.multipart_recovery_target(uuid,uuid,text,text)',null,array['tw_attachment_http_cleanup_owner']::text[],null),
 ('tw_identity.multipart_record_recovered(uuid,uuid,uuid,uuid,text,text,text,text,uuid,integer,bigint,text,text)',null,array['tw_attachment_http_cleanup_owner']::text[],null),
 ('tw_identity.multipart_release_capacity(uuid,uuid,uuid,uuid,uuid,text,text,text,text)',null,array['tw_attachment_http_cleanup_owner']::text[],null),
 ('tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.record_output_stored(uuid,uuid,uuid,text)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_released_output_page(uuid,uuid,integer)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_released_output_target(uuid,uuid)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.require_staff_output_transfer()',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)',null,array['tw_attachment_http_owner']::text[],null),
 ('tw_identity.service_staff_output_command(uuid,integer,jsonb)',null,array['tw_attachment_http_owner']::text[],null);
create function pg_temp.assert_machine_matrix() returns void language plpgsql as $t$
declare x record; r text; f oid; n oid; actual_owner text; actual_definer boolean; expected_exec boolean;
 roles text[]:=array['tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner','anon','authenticated','service_role','supabase_auth_admin','authenticator'];
 owners text[]:=array['tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'];
 machine_roles text[]:=array['tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner'];
begin
 if (select count(*) from machine_expected where sig like 'public.%')<>39 or
    (select count(*) from machine_expected where sig like 'tw_attachment_http_private.%')<>45 or
    (select count(*) from machine_expected where sig like 'tw_identity.%' or sig='auth.jwt()')<>38 then raise exception 'Matrix coverage';end if;
 -- Deny an unlisted overload or extra operation in the candidate namespaces.
 if exists(select 1 from pg_proc p join pg_namespace s on s.oid=p.pronamespace
  where (s.nspname='tw_attachment_http_private' or (s.nspname='public' and left(p.proname,19)='tw_attachment_http_'))
  and not exists(select 1 from machine_expected e where to_regprocedure(e.sig)::oid=p.oid))
 then raise exception 'Matrix unexpected signature';end if;
 foreach r in array machine_roles loop
  if not exists(select 1 from pg_roles where rolname=r and not(rolcanlogin or rolinherit or rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls)) then raise exception 'Matrix role attributes %',r;end if;
  -- No membership in another role, including NOINHERIT/SET ROLE paths.
  if exists(select 1 from pg_roles m where m.rolname<>r and pg_has_role(r,m.oid,'MEMBER')) then raise exception 'Matrix role membership %',r;end if;
 end loop;
 if exists(select 1 from pg_roles m where m.rolname=any(roles) and exists(select 1 from unnest(owners) o where o<>m.rolname and pg_has_role(m.oid,o,'MEMBER'))) then raise exception 'Matrix owner membership';end if;
 for x in select * from machine_expected order by sig loop
  f:=to_regprocedure(x.sig)::oid;
  if f is null then raise exception 'Matrix missing signature %',x.sig;end if;
  select p.pronamespace,pg_get_userbyid(p.proowner),p.prosecdef into n,actual_owner,actual_definer from pg_proc p where p.oid=f;
  if x.owner_name is not null and actual_owner<>x.owner_name then raise exception 'Matrix wrong owner %',x.sig;end if;
  if x.definer is not null and actual_definer is distinct from x.definer then raise exception 'Matrix wrong security mode %',x.sig;end if;
  -- The minimal local auth.jwt() stand-in retains default PUBLIC EXECUTE;
  -- schema USAGE is checked separately; do not infer hosted Auth ACL parity.
  if x.allowed is null then
   if x.sig<>'auth.jwt()' or not has_function_privilege('tw_attachment_http_guard_owner',f,'EXECUTE') or not has_schema_privilege('tw_attachment_http_guard_owner',n,'USAGE') then raise exception 'Matrix mock JWT helper';end if;
   continue;
  end if;
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'Matrix PUBLIC execute %',x.sig;end if;
  foreach r in array roles loop
   -- Canonical dependencies compare the six machine roles only. Ordinary
   -- historical/browser grants are a distinct existing contract.
   if x.sig like 'tw_identity.%' and not(r=any(machine_roles)) then continue;end if;
   expected_exec:=r=any(x.allowed);
   if has_function_privilege(r,f,'EXECUTE') is distinct from expected_exec then raise exception 'Matrix execute % %',r,x.sig;end if;
   if expected_exec and not has_schema_privilege(r,n,'USAGE') then raise exception 'Matrix missing schema usage % %',r,x.sig;end if;
   if r<>actual_owner and has_function_privilege(r,f,'EXECUTE WITH GRANT OPTION') then raise exception 'Matrix grant option % %',r,x.sig;end if;
  end loop;
 end loop;
end $t$;
select pg_temp.assert_machine_matrix();
-- Mutations are isolated in exception subtransactions and must be
-- detected by the exact assertion, not by arbitrary unrelated failures.
do $t$
begin
 begin
  grant execute on function public.tw_attachment_http_transfer_probe() to public;
  perform pg_temp.assert_machine_matrix();
  raise exception 'Undetected PUBLIC privilege drift';
 exception when raise_exception then
  if sqlerrm not like 'Matrix PUBLIC execute %' then raise;end if;
 end;
 begin
  grant execute on function public.tw_attachment_http_transfer_probe() to tw_attachment_http_cleanup;
  perform pg_temp.assert_machine_matrix();
  raise exception 'Undetected cross-purpose grant';
 exception when raise_exception then
  if sqlerrm not like 'Matrix execute %' then raise;end if;
 end;
 begin
  grant tw_attachment_http_cleanup_owner to tw_attachment_http_owner;
  perform pg_temp.assert_machine_matrix();
  raise exception 'Undetected role membership';
 exception when raise_exception then
  if sqlerrm not like 'Matrix role membership %' then raise;end if;
 end;
 begin
  grant execute on function tw_attachment_http_private.machine_claims_ok(text,jsonb) to tw_attachment_http_cleanup;
  perform pg_temp.assert_machine_matrix();
  raise exception 'Undetected raw guard grant';
 exception when raise_exception then
  if sqlerrm not like 'Matrix execute %' then raise;end if;
 end;
 begin
  grant execute on function public.tw_attachment_http_transfer_probe() to tw_attachment_http_transfer with grant option;
  perform pg_temp.assert_machine_matrix();
  raise exception 'Undetected grant option';
 exception when raise_exception then
  if sqlerrm not like 'Matrix grant option %' then raise;end if;
 end;
end $t$;
select pg_temp.assert_machine_matrix();
rollback;
select 'EXACT MACHINE PRIVILEGE MATRIX FIXTURE PASSED' as result;
