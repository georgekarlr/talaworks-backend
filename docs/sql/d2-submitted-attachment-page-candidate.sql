-- D2 scalable listing foundation. Apply after mixed runtime with all gates disabled.
-- No public wrapper, new grant, or runtime activation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled) then raise exception 'D2 submitted attachment page requires all thirteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 submitted attachment page requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('submitted_attachment_page','submitted_attachment_page_authorized','tw_d2_submitted_attachment_page')) then raise exception 'D2 submitted attachment page objects already exist';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.attachment_reservations'::regclass,'tw_identity.committed_attachments'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.attachment_rule_versions'::regclass,'tw_identity.attachment_destinations'::regclass) and relrowsecurity)<>5 then raise exception 'D2 submitted attachment page requires private attachment tables';end if;
 if (select count(*) from pg_index where indisvalid and indisready and indexrelid in ('tw_identity.committed_attachments_pkey'::regclass,'tw_identity.committed_attachments_reservation_id_key'::regclass,'tw_identity.attachment_transfer_attempts_pkey'::regclass,'tw_identity.attachment_reservations_slot'::regclass))<>4 then raise exception 'D2 submitted attachment page prerequisite indexes invalid';end if;
 if not has_function_privilege('authenticated','tw_identity.submitted_attachment_list(uuid)','EXECUTE') or not has_function_privilege('tw_attachment_service','tw_identity.service_attachment_read_target(uuid,uuid)','EXECUTE') then raise exception 'Existing attachment read permissions differ';end if;
end $guard$;
create function tw_identity.submitted_attachment_page(
 p_submission uuid,p_after uuid,p_limit integer
) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare r tw_identity.data_submissions%rowtype; result jsonb;
begin
 -- Reauthorize even when continuing from a cursor; the cursor is not a grant.
 r:=tw_identity.attachment_read_scope(p_submission);
 if p_limit is null or p_limit<1 or p_limit>100 then
  raise exception 'Invalid page size' using errcode='22023';
 end if;
 -- Use the already exposed opaque attachment ID as an exclusive keyset cursor.
 -- Apply scope/visibility predicates before LIMIT. Never aggregate the full list.
 -- A changed destination or removed attachment may disappear between requests.
 with page_rows as materialized (
  select c.id as attachment_id,x.slot_id,f.value->>'label' as label,
   x.expected_bytes as bytes,x.expected_mime as mime
  from tw_identity.attachment_reservations x
  join tw_identity.committed_attachments c on c.reservation_id=x.id
  join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id and t.state='committed'
  join tw_identity.attachment_rule_versions v on v.org_id=x.org_id and v.group_id=x.group_id and v.rule_version=x.rule_version and v.destination_id=x.destination_id
  join tw_identity.attachment_destinations d on d.id=x.destination_id and d.mode=v.mode and tw_identity.runtime_destination_registered(d.id) and d.enabled and d.verified_at is not null
  cross join lateral jsonb_array_elements(v.slots) f(value)
  where x.submission_id=r.id and x.org_id=r.org_id and x.group_id=r.group_id and x.applicant_id=r.applicant_id
   and x.rule_version=r.rule_version and x.released_at is null and x.cleanup_requested_at is null
   and (f.value->>'slotId')::uuid=x.slot_id
   and (p_after is null or c.id>p_after)
  order by c.id
  limit p_limit+1
 ), visible_rows as (
  select * from page_rows order by attachment_id limit p_limit
 )
 select jsonb_build_object('submissionId',r.id,
  'items',coalesce((select jsonb_agg(jsonb_build_object(
   'attachmentId',a.attachment_id,'slotId',a.slot_id,'label',a.label,'bytes',a.bytes,'mime',a.mime
  ) order by a.attachment_id) from visible_rows a),'[]'::jsonb),
  'nextCursor',case when (select count(*) from page_rows)>p_limit
   then (select attachment_id from visible_rows order by attachment_id desc limit 1)
   else null end)
 into result;
 return result;
end $$;
revoke all on function tw_identity.submitted_attachment_page(uuid,uuid,integer)
 from public,anon,authenticated,tw_attachment_cleanup,tw_attachment_service;
-- No new operational grants or public wrapper in this increment.
do $guard$
declare r text; f oid;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.submitted_attachment_page(uuid,uuid,integer) from service_role';
 end if;
 select p.oid into strict f from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname='submitted_attachment_page' and p.prosecdef and p.provolatile='s' and 'search_path=""'=any(p.proconfig);
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('submitted_attachment_page','tw_d2_submitted_attachment_page')) then raise exception 'D2 submitted attachment page public wrapper exposed';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if has_function_privilege(r,f,'EXECUTE') then raise exception 'D2 submitted attachment page exposed: %',r;end if;
   if exists(select 1 from pg_class c where c.oid in ('tw_identity.attachment_reservations'::regclass,'tw_identity.committed_attachments'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.attachment_rule_versions'::regclass,'tw_identity.attachment_destinations'::regclass) and has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')) then raise exception 'D2 submitted attachment page column access exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 submitted attachment page relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 submitted attachment page auth relation boundary failed';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE')) is distinct from array['attachment_bind_runtime','attachment_runtime_preflight','commit_verified_attachment','record_attachment_stored','service_attachment_read_target','service_claim_attachment','service_file_command','service_file_control','service_file_create','service_file_form','service_open_file_intake','service_reserve_attachment'] then raise exception 'D2 submitted attachment page service allowlist invalid';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE')) is distinct from array['bound_storage_cleanup_target','finish_bound_storage_cleanup'] then raise exception 'D2 submitted attachment page worker allowlist invalid';end if;
 if not has_function_privilege('authenticated','tw_identity.submitted_attachment_list(uuid)','EXECUTE') or not has_function_privilege('tw_attachment_service','tw_identity.service_attachment_read_target(uuid,uuid)','EXECUTE') then raise exception 'Existing attachment read permissions changed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled) then raise exception 'D2 submitted attachment page changed disabled gates';end if;
 begin
  perform tw_identity.submitted_attachment_page(null::uuid,null::uuid,1);
  raise exception 'D2 submitted attachment page unauthorized first page accepted';
 exception when insufficient_privilege then null;
 end;
 begin
  perform tw_identity.submitted_attachment_page('70000000-0000-4000-8000-000000000001'::uuid,'70000000-0000-4000-8000-000000000002'::uuid,100);
  raise exception 'D2 submitted attachment page unauthorized continuation accepted';
 exception when insufficient_privilege then null;
 end;
end $guard$;
commit;
