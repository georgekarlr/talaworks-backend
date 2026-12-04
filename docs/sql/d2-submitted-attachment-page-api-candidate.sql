-- RPC boundary after private pagination foundation; all features remain disabled.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled) then raise exception 'D2 submitted attachment page API requires all thirteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 submitted attachment page API requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('submitted_attachment_page_authorized','tw_d2_submitted_attachment_page')) or exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='attachment_pages_enabled') then raise exception 'D2 submitted attachment page API objects already exist';end if;
 if not exists(select 1 from pg_proc where oid='tw_identity.submitted_attachment_page(uuid,uuid,integer)'::regprocedure and prosecdef and provolatile='s' and 'search_path=""'=any(proconfig)) then raise exception 'D2 submitted attachment page API prerequisite missing';end if;
 if not has_schema_privilege('authenticated','tw_identity','USAGE') or not has_function_privilege('authenticated','tw_identity.submitted_attachment_list(uuid)','EXECUTE') or not has_function_privilege('tw_attachment_service','tw_identity.service_attachment_read_target(uuid,uuid)','EXECUTE') then raise exception 'Existing attachment read permissions differ';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.attachment_reservations'::regclass,'tw_identity.committed_attachments'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.attachment_rule_versions'::regclass,'tw_identity.attachment_destinations'::regclass) and relrowsecurity)<>5 then raise exception 'D2 submitted attachment page API requires private attachment tables';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column attachment_pages_enabled boolean not null default false;
create function tw_identity.submitted_attachment_page_authorized(p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_pages_enabled) then
  raise exception 'Attachment pages unavailable' using errcode='42501';
 end if;
 return tw_identity.submitted_attachment_page(p_submission,p_after,p_limit);
end $$;
revoke all on function tw_identity.submitted_attachment_page_authorized(uuid,uuid,integer)
 from public,anon,authenticated,tw_attachment_cleanup,tw_attachment_service;
grant execute on function tw_identity.submitted_attachment_page_authorized(uuid,uuid,integer) to authenticated;
create function public.tw_d2_submitted_attachment_page(p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language sql stable security invoker set search_path='' as $$
 select tw_identity.submitted_attachment_page_authorized(p_submission,p_after,p_limit)
$$;
revoke all on function public.tw_d2_submitted_attachment_page(uuid,uuid,integer)
 from public,anon,authenticated,tw_attachment_cleanup,tw_attachment_service;
grant execute on function public.tw_d2_submitted_attachment_page(uuid,uuid,integer) to authenticated;
-- Only authenticated may execute the gated boundary; the underlying page stays private.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.submitted_attachment_page_authorized(uuid,uuid,integer),public.tw_d2_submitted_attachment_page(uuid,uuid,integer) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where ((n.nspname='tw_identity' and p.proname='submitted_attachment_page_authorized' and p.prosecdef) or (n.nspname='public' and p.proname='tw_d2_submitted_attachment_page' and not p.prosecdef)) and p.provolatile='s' and 'search_path=""'=any(p.proconfig))<>2 then raise exception 'D2 submitted attachment page API attributes invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('submitted_attachment_page','submitted_attachment_page_authorized','tw_d2_submitted_attachment_page'))<>3 then raise exception 'D2 submitted attachment page API function inventory invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='tw_identity' and p.proname in ('submitted_attachment_page','submitted_attachment_page_authorized')) or (n.nspname='public' and p.proname='tw_d2_submitted_attachment_page') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 submitted attachment page API public ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') is distinct from (r='authenticated' and f.proname<>'submitted_attachment_page') then raise exception 'D2 submitted attachment page API function permission invalid: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c where c.oid in ('tw_identity.attachment_reservations'::regclass,'tw_identity.committed_attachments'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.attachment_rule_versions'::regclass,'tw_identity.attachment_destinations'::regclass,'tw_identity.data_intake_gate'::regclass) and has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')) then raise exception 'D2 submitted attachment page API column access exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 submitted attachment page API relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 submitted attachment page API auth relation boundary failed';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE')) is distinct from array['attachment_bind_runtime','attachment_runtime_preflight','commit_verified_attachment','record_attachment_stored','service_attachment_read_target','service_claim_attachment','service_file_command','service_file_control','service_file_create','service_file_form','service_open_file_intake','service_reserve_attachment'] then raise exception 'D2 submitted attachment page API service allowlist invalid';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE')) is distinct from array['bound_storage_cleanup_target','finish_bound_storage_cleanup'] then raise exception 'D2 submitted attachment page API worker allowlist invalid';end if;
 if not has_function_privilege('authenticated','tw_identity.submitted_attachment_list(uuid)','EXECUTE') or not has_function_privilege('tw_attachment_service','tw_identity.service_attachment_read_target(uuid,uuid)','EXECUTE') then raise exception 'Existing attachment read permissions changed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled) then raise exception 'D2 submitted attachment page API requires all fourteen gates disabled';end if;
 if not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='attachment_pages_enabled' and data_type='boolean' and is_nullable='NO' and column_default='false') then raise exception 'D2 submitted attachment page API gate default invalid';end if;
end $guard$;
-- Exercise the gated boundary as the real database role without enabling any feature.
set local role authenticated;
do $guard$
begin
 begin
  perform public.tw_d2_submitted_attachment_page(null::uuid,null::uuid,1);
  raise exception 'D2 submitted attachment page API disabled first page accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Attachment pages unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.submitted_attachment_page_authorized('70000000-0000-4000-8000-000000000001'::uuid,'70000000-0000-4000-8000-000000000002'::uuid,100);
  raise exception 'D2 submitted attachment page API disabled continuation accepted';
 exception when insufficient_privilege then
  if SQLERRM<>'Attachment pages unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.submitted_attachment_page(null::uuid,null::uuid,1);
  raise exception 'D2 submitted attachment page API private helper exposed';
 exception when insufficient_privilege then
  if SQLERRM not like 'permission denied for function submitted_attachment_page%' then raise;end if;
 end;
end $guard$;
reset role;
commit;
