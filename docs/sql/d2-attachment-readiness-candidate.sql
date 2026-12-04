-- Bounded applicant attachment summary, private candidate only.
-- Not a submit authorization. Mutations still run the existing locked checks.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled) then raise exception 'D2 attachment readiness requires all eighteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 attachment readiness requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname='my_attachment_readiness') then raise exception 'D2 attachment readiness already exists';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.attachment_reservations'::regclass,'tw_identity.committed_attachments'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.attachment_rule_versions'::regclass,'tw_identity.attachment_destinations'::regclass,'tw_identity.group_attachment_plans'::regclass,'tw_identity.data_submissions'::regclass,'tw_identity.intake_rule_versions'::regclass) and relrowsecurity)<>8 then raise exception 'D2 attachment readiness private tables invalid';end if;
 if (select count(*) from pg_index where indisvalid and indisready and indexrelid in ('tw_identity.attachment_reservations_slot'::regclass,'tw_identity.attachment_live_capacity'::regclass,'tw_identity.committed_attachments_reservation_id_key'::regclass,'tw_identity.attachment_transfer_attempts_pkey'::regclass,'tw_identity.attachment_rule_versions_pkey'::regclass,'tw_identity.group_attachment_plans_pkey'::regclass))<>6 then raise exception 'D2 attachment readiness indexes invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 attachment readiness prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 attachment readiness prerequisite cleanup allowlist invalid';end if;
end $guard$;
create function tw_identity.my_attachment_readiness(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype;
 result jsonb; allowed boolean; allocation_ok boolean;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 if not found then raise exception 'File rules unavailable' using errcode='42501';end if;
 allowed:=coalesce(tw_identity.destination_accepts_new_files(v.destination_id) and r.rule_version=(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id)
 and tw_identity.native_applicant_eligible(r.org_id,r.group_id)
 and exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots)
 and exists(select 1 from tw_identity.attachment_destinations d where d.id=v.destination_id and d.org_id=r.org_id and d.group_id=r.group_id and d.enabled and d.verified_at is not null and d.mode=v.mode),false);
 allocation_ok:=exists(select 1 from tw_identity.attachment_destinations d where d.id=v.destination_id and tw_identity.destination_charged_bytes(d.id)<=d.quota_bytes);
 -- Count across the complete active reservation set, including unresolved rows.
 -- Never use page length or return provider identifiers or full item arrays.
 with policies as (
  select (f->>'slotId')::uuid as slot_id,(f->>'minFiles')::bigint as minimum,
   (f->>'maxFiles')::bigint as maximum,(f->>'maxBytes')::bigint as max_bytes,f->'allowedMimeTypes' as mimes
  from jsonb_array_elements(v.slots) f
 ), classified as (
  select x.slot_id,coalesce(x.cleanup_requested_at is null and t.state='committed' and c.id is not null
   and x.org_id=r.org_id and x.group_id=r.group_id and x.applicant_id=a and x.rule_version=v.rule_version
   and x.destination_id=v.destination_id and p.slot_id is not null
   and (p.max_bytes is null or x.expected_bytes<=p.max_bytes) and p.mimes ? x.expected_mime,false) as valid
  from tw_identity.attachment_reservations x
  left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id
  left join tw_identity.committed_attachments c on c.reservation_id=x.id
  left join policies p on p.slot_id=x.slot_id
  where x.submission_id=r.id and x.released_at is null
 ), counts as (
  select slot_id,count(*) as active_count,count(*) filter(where valid) as committed_count
  from classified group by slot_id
 ), slot_counts as (
  select p.slot_id,p.minimum,p.maximum,coalesce(c.active_count,0) as active_count,coalesce(c.committed_count,0) as committed_count
  from policies p left join counts c on c.slot_id=p.slot_id
 ), totals as (
  select count(*) as active_count,count(*) filter(where not valid) as blocking_count from classified
 )
 select jsonb_build_object('submissionId',r.id,'revision',r.revision,'ruleVersion',r.rule_version,
  'canUpload',allowed,'allocationWithinQuota',allocation_ok,
  'activeCount',totals.active_count,'blockingCount',totals.blocking_count,
  'attachmentRequirementsMet',allowed and allocation_ok and totals.blocking_count=0
    and not exists(select 1 from slot_counts c where c.committed_count<c.minimum or (c.maximum is not null and c.committed_count>c.maximum)),
  'slotCounts',coalesce((select jsonb_agg(jsonb_build_object('slotId',c.slot_id,'activeCount',c.active_count,'committedCount',c.committed_count) order by c.slot_id) from slot_counts c),'[]'::jsonb))
 into result from totals;
 return result;
end $$;
revoke all on function tw_identity.my_attachment_readiness(uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
do $guard$
declare r text; f oid:='tw_identity.my_attachment_readiness(uuid)'::regprocedure;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.my_attachment_readiness(uuid) from service_role';
 end if;
 if not exists(select 1 from pg_proc where oid=f and prosecdef and provolatile='s' and 'search_path=""'=any(proconfig)) or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='my_attachment_readiness') then raise exception 'D2 attachment readiness function boundary invalid';end if;
 if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 attachment readiness PUBLIC ACL exposed';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if has_function_privilege(r,f,'EXECUTE') then raise exception 'D2 attachment readiness exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 attachment readiness private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 attachment readiness Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 attachment readiness service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 attachment readiness cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled) then raise exception 'D2 attachment readiness changed disabled gates';end if;
 begin
  perform tw_identity.my_attachment_readiness(null::uuid);
  raise exception 'D2 attachment readiness unauthorized null submission accepted';
 exception when insufficient_privilege then null;
 end;
 begin
  perform tw_identity.my_attachment_readiness('70000000-0000-4000-8000-000000000001'::uuid);
  raise exception 'D2 attachment readiness unauthorized submission accepted';
 exception when insufficient_privilege then null;
 end;
 if tw_identity.destination_accepts_new_files(null::uuid) is distinct from false then raise exception 'D2 attachment readiness invalid destination admitted';end if;
end $guard$;
commit;
