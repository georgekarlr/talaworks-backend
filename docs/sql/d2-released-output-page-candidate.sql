-- Private released document pagination after D2 output commands, all gates disabled.
-- No new operational grants or HTTP activation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled) then raise exception 'D2 released output page requires all fourteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 released output page requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('released_output_page','released_output_page_authorized','tw_d2_released_output_page')) then raise exception 'D2 released output page objects already exist';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass) and relrowsecurity)<>4 then raise exception 'D2 released output page requires private output tables';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and ((t.tgname='freeze_released_draft' and t.tgrelid='tw_identity.approval_output_drafts'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=27) or (t.tgname='freeze_released_reservation' and t.tgrelid='tw_identity.approval_output_reservations'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=31) or (t.tgname='output_release_immutable' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_immutable()'::regprocedure and t.tgtype=27) or (t.tgname='validate_output_release_insert' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_insert()'::regprocedure and t.tgtype=7) or (t.tgname='approval_output_release_boundary' and t.tgrelid='tw_identity.data_case_workflow'::regclass and t.tgfoid='tw_identity.guard_approval_output_decision()'::regprocedure and t.tgtype=23) or (t.tgname='approval_output_rule_immutable' and t.tgrelid='tw_identity.approval_output_rule_versions'::regclass and t.tgfoid='tw_identity.guard_approval_output_rule()'::regprocedure and t.tgtype=31)))<>6 then raise exception 'D2 released output page requires release guards';end if;
 if (select count(*) from pg_index where indisvalid and indisready and indexrelid in ('tw_identity.approval_output_releases_submission_id_key'::regclass,'tw_identity.approval_output_drafts_pkey'::regclass,'tw_identity.approval_output_reservations_attachment_id_key'::regclass,'tw_identity.approval_output_reservations_draft_id_request_key_key'::regclass,'tw_identity.approval_output_rule_versions_pkey'::regclass))<>5 then raise exception 'D2 released output page prerequisite indexes invalid';end if;
end $guard$;
create function tw_identity.released_output_page(p_submission uuid,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare s tw_identity.data_submissions%rowtype; result jsonb;
begin
 s:=tw_identity.released_output_scope(p_submission);
 if p_limit is null or p_limit<1 or p_limit>100 then
  raise exception 'Invalid page size' using errcode='22023';
 end if;
 -- Use exactly the existing canonical release relation, not draft reservations.
 -- Unavailable destinations remain visible with available=false, as in the old list.
 with page_rows as materialized (
  select r.attachment_id,r.slot_id,r.label,r.bytes,r.mime,r.destination_id
  from tw_identity.released_output_rows(s.id) r
  where p_after is null or r.attachment_id>p_after
  order by r.attachment_id limit p_limit+1
 ), visible_rows as (
  select * from page_rows order by attachment_id limit p_limit
 )
 select jsonb_build_object('submissionId',s.id,
  'items',coalesce((select jsonb_agg(jsonb_build_object(
   'attachmentId',a.attachment_id,'slotId',a.slot_id,'label',a.label,'bytes',a.bytes,'mime',a.mime,
   'available',tw_identity.runtime_destination_registered(a.destination_id)
  ) order by a.attachment_id) from visible_rows a),'[]'::jsonb),
  'nextCursor',case when (select count(*) from page_rows)>p_limit
   then (select attachment_id from visible_rows order by attachment_id desc limit 1) else null end)
 into result;
 return result;
end $$;
revoke all on function tw_identity.released_output_page(uuid,uuid,integer)
 from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Private page and existing release helpers remain ungranted.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.released_output_page(uuid,uuid,integer) from service_role';
 end if;
 if not exists(select 1 from pg_proc where oid='tw_identity.released_output_page(uuid,uuid,integer)'::regprocedure and prosecdef and provolatile='s' and 'search_path=""'=any(proconfig)) or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('released_output_page','tw_d2_released_output_page')) then raise exception 'D2 released output page function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('released_output_page','released_output_scope','released_output_rows','released_output_list') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 released output page public ACL exposed: %',f.proname;end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 released output page function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c where c.oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass) and has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')) then raise exception 'D2 released output page column access exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 released output page relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 released output page auth relation boundary failed';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE')) is distinct from array['attachment_bind_runtime','attachment_runtime_preflight','commit_verified_attachment','record_attachment_stored','service_attachment_read_target','service_claim_attachment','service_file_command','service_file_control','service_file_create','service_file_form','service_open_file_intake','service_reserve_attachment'] then raise exception 'D2 released output page service allowlist invalid';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE')) is distinct from array['bound_storage_cleanup_target','finish_bound_storage_cleanup'] then raise exception 'D2 released output page worker allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled) then raise exception 'D2 released output page changed disabled gates';end if;
 begin
  perform tw_identity.released_output_page(null::uuid,null::uuid,1);
  raise exception 'D2 released output page unauthorized first page accepted';
 exception when insufficient_privilege then null;
 end;
 begin
  perform tw_identity.released_output_page('70000000-0000-4000-8000-000000000001'::uuid,'70000000-0000-4000-8000-000000000002'::uuid,100);
  raise exception 'D2 released output page unauthorized continuation accepted';
 exception when insufficient_privilege then null;
 end;
end $guard$;
commit;
