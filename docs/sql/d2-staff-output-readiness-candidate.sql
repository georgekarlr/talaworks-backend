-- Private staff output readiness summary; no operational grant or activation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled) then raise exception 'D2 staff readiness requires all fifteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 staff readiness requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname='staff_output_readiness') then raise exception 'D2 staff readiness already exists';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass) and relrowsecurity)<>4 then raise exception 'D2 staff readiness requires private output tables';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and ((t.tgname='freeze_released_draft' and t.tgrelid='tw_identity.approval_output_drafts'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=27) or (t.tgname='freeze_released_reservation' and t.tgrelid='tw_identity.approval_output_reservations'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=31) or (t.tgname='output_release_immutable' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_immutable()'::regprocedure and t.tgtype=27) or (t.tgname='validate_output_release_insert' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_insert()'::regprocedure and t.tgtype=7) or (t.tgname='approval_output_release_boundary' and t.tgrelid='tw_identity.data_case_workflow'::regclass and t.tgfoid='tw_identity.guard_approval_output_decision()'::regprocedure and t.tgtype=23) or (t.tgname='approval_output_rule_immutable' and t.tgrelid='tw_identity.approval_output_rule_versions'::regclass and t.tgfoid='tw_identity.guard_approval_output_rule()'::regprocedure and t.tgtype=31)))<>6 then raise exception 'D2 staff readiness release guards invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>14 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure)) then raise exception 'D2 staff readiness prerequisite service allowlist invalid';end if;
end $guard$;
create function tw_identity.staff_output_readiness(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); s tw_identity.data_submissions%rowtype; v tw_identity.approval_output_rule_versions%rowtype; d tw_identity.approval_output_drafts%rowtype;
 role_name text; result jsonb; ready boolean; is_released boolean; allocation_ok boolean; allowed boolean;
begin
 perform tw_identity.require_data_processing();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and approval_output_enabled) then raise exception 'Output management unavailable' using errcode='42501';end if;
 select * into s from tw_identity.data_submissions where id=p_submission and status='submitted';
 if not found or s.applicant_id=a then raise exception 'Access denied' using errcode='42501';end if;
 role_name:=tw_identity.data_staff_role(s.org_id,s.group_id,a);
 if role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.approval_output_rule_versions where org_id=s.org_id and group_id=s.group_id and rule_version=s.rule_version;
 if not found or v.policy='status_only' then
  return jsonb_build_object('submissionId',s.id,'caseRevision',s.revision,'policy','status_only','draftId',null,'revision',null,'released',false,
   'activeCount',0,'blockingCount',0,'slotCounts','[]'::jsonb,'outputRequirementsMet',false,'canReviewRelease',false);
 end if;
 select * into d from tw_identity.approval_output_drafts where submission_id=s.id;
 is_released:=exists(select 1 from tw_identity.approval_output_releases where submission_id=s.id);
 -- Reuse the same canonical whole-draft predicate as the release transaction.
 ready:=coalesce(tw_identity.output_ready_for_release(d.id,v.slots,v.destination_id),false);
 allocation_ok:=exists(select 1 from tw_identity.attachment_destinations dst where dst.id=v.destination_id and tw_identity.destination_charged_bytes(dst.id)<=dst.quota_bytes);
 allowed:=coalesce(ready and allocation_ok and not is_released and d.case_revision=s.revision and role_name in ('Owner','Manager','Approver')
  and tw_identity.configured_destination_accepts_new_files(v.destination_id)
  and exists(select 1 from tw_identity.groups g where g.org_id=s.org_id and g.id=s.group_id and g.status<>'archived')
  and exists(select 1 from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state='in_review'),false);
 with policies as (
  select (f->>'slotId')::uuid as slot_id,(f->>'maxBytes')::bigint as max_bytes,f->'allowedMimeTypes' as mimes from jsonb_array_elements(v.slots) f
 ), classified as (
  select r.slot_id,coalesce(r.cleanup_key is null and r.committed_at is not null and r.attachment_id is not null and r.generation is not null
   and r.destination_id=v.destination_id and p.slot_id is not null and (p.max_bytes is null or r.expected_bytes<=p.max_bytes) and p.mimes ? r.expected_mime,false) as valid
  from tw_identity.approval_output_reservations r left join policies p on p.slot_id=r.slot_id
  where r.draft_id=d.id and r.released_at is null
 ), counts as (
  select slot_id,count(*) as active_count,count(*) filter(where valid) as committed_count from classified group by slot_id
 ), totals as (
  select count(*) as active_count,count(*) filter(where not valid) as blocking_count from classified
 )
 select jsonb_build_object('submissionId',s.id,'caseRevision',s.revision,'policy',v.policy,'draftId',d.id,'revision',d.revision,'released',is_released,
  'activeCount',totals.active_count,'blockingCount',totals.blocking_count,'outputRequirementsMet',ready,'canReviewRelease',allowed,
  'slotCounts',coalesce((select jsonb_agg(jsonb_build_object('slotId',p.slot_id,'activeCount',coalesce(c.active_count,0),'committedCount',coalesce(c.committed_count,0)) order by p.slot_id)
   from policies p left join counts c on c.slot_id=p.slot_id),'[]'::jsonb))
 into result from totals;
 return result;
end $$;
revoke all on function tw_identity.staff_output_readiness(uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Readiness is an advisory projection, not a new operational grant.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.staff_output_readiness(uuid) from service_role';
 end if;
 if not exists(select 1 from pg_proc where oid='tw_identity.staff_output_readiness(uuid)'::regprocedure and prosecdef and provolatile='s' and 'search_path=""'=any(proconfig)) or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='staff_output_readiness') then raise exception 'D2 staff readiness function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('staff_output_readiness','staff_output_status','output_ready_for_release','approve_and_release_output') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 staff readiness public ACL exposed: %',f.proname;end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 staff readiness function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c where c.oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass,'tw_identity.data_intake_gate'::regclass) and has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')) then raise exception 'D2 staff readiness column access exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 staff readiness relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 staff readiness auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>14 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure)) then raise exception 'D2 staff readiness service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>2 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 staff readiness cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled) then raise exception 'D2 staff readiness changed disabled gates';end if;
 begin
  perform tw_identity.staff_output_readiness(null::uuid);
  raise exception 'D2 staff readiness unauthorized null submission accepted';
 exception when insufficient_privilege then null;
 end;
 begin
  perform tw_identity.staff_output_readiness('70000000-0000-4000-8000-000000000001'::uuid);
  raise exception 'D2 staff readiness unauthorized submission accepted';
 exception when insufficient_privilege then null;
 end;
 if tw_identity.output_ready_for_release(null::uuid,'[]'::jsonb,null::uuid) is distinct from false then raise exception 'D2 staff readiness missing draft accepted';end if;
end $guard$;
commit;
