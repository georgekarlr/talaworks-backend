-- D2.17: staged endpoint bridge, no operational grants.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled) then raise exception 'D2 output command requires all thirteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 output command requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname='service_output_command') then raise exception 'D2 output command already exists';end if;
 if not has_function_privilege('authenticated','tw_identity.data_staff_detail(uuid,uuid,uuid)','EXECUTE') or not has_function_privilege('authenticated','tw_identity.data_staff_command(uuid,uuid,uuid,integer,text,text)','EXECUTE') then raise exception 'Existing staff permissions differ';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass) and relrowsecurity)<>4 then raise exception 'D2 output command requires private output tables';end if;
 if not exists(select 1 from pg_trigger where not tgisinternal and tgenabled='O' and tgname='approval_output_release_boundary' and tgrelid='tw_identity.data_case_workflow'::regclass and tgfoid='tw_identity.guard_approval_output_decision()'::regprocedure and tgtype=23) then raise exception 'D2 output command approval guard missing';end if;
end $guard$;
create function tw_identity.service_output_command(p_submission uuid,p_command jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare before_state jsonb; after_state jsonb; d uuid; k text;
begin
 before_state:=tw_identity.staff_output_status(p_submission);
 if p_command is null or jsonb_typeof(p_command)<>'object' then raise exception 'Invalid output command' using errcode='22023';end if;
 k:=p_command->>'kind';
 if k='create' then
  perform tw_identity.create_output_draft(p_submission,(p_command->>'caseRevision')::integer);
 else
  d:=(p_command->>'draftId')::uuid;
  if d is null or d is distinct from (before_state->>'draftId')::uuid or not exists(select 1 from tw_identity.approval_output_drafts where id=d and submission_id=p_submission) or p_command->'confirm' is distinct from 'true'::jsonb then raise exception 'Invalid output scope or confirmation' using errcode='42501';end if;
  case k
   when 'take_over' then perform tw_identity.take_over_output_draft(d,(p_command->>'caseRevision')::integer,(p_command->>'revision')::integer,true);
   when 'remove' then perform tw_identity.request_output_cleanup(d,(p_command->>'reservationId')::uuid,(p_command->>'revision')::integer);
   when 'approve_release' then perform tw_identity.approve_and_release_output(d,(p_command->>'caseRevision')::integer,(p_command->>'revision')::integer,p_command->>'reason',true);
   else raise exception 'Invalid output command' using errcode='22023';
  end case;
 end if;
 after_state:=tw_identity.staff_output_status(p_submission);
 return after_state;
end $$;
revoke all on function tw_identity.service_output_command(uuid,jsonb) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Legacy approve is not offered until the atomic output transaction has inserted its release row.
create or replace function tw_identity.data_staff_detail(p_org uuid,p_group uuid,p_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); v_role text; r tw_identity.data_submissions%rowtype; v tw_identity.intake_rule_versions%rowtype; st jsonb; allowed text[]:='{}'; g tw_identity.groups%rowtype;
begin
 perform tw_identity.require_data_processing();
 v_role:=tw_identity.data_staff_role(p_org,p_group,a);
 if v_role is null or v_role not in ('Owner','Manager','Processor','Approver','Viewer') then raise exception 'Access denied' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where org_id=p_org and group_id=p_group and id=p_id and status='submitted';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into strict v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group and version=r.rule_version;
 select * into strict g from tw_identity.groups where org_id=p_org and id=p_group;
 st:=tw_identity.data_case_state(p_id);
 if g.status<>'archived' and r.applicant_id<>a then
  if st->>'state'='received' and v_role in ('Owner','Manager','Processor','Approver') then allowed:=array['start_review'];
  elsif st->>'state'='in_review' and v_role in ('Owner','Manager','Approver') then allowed:=array['approve','reject'];
  elsif st->>'state' in ('approved','rejected') and v_role in ('Owner','Manager','Approver') then allowed:=array['close'];end if;
 end if;
 if 'approve'=any(allowed) and exists(select 1 from tw_identity.approval_output_rule_versions x where x.org_id=r.org_id and x.group_id=r.group_id and x.rule_version=r.rule_version and x.policy<>'status_only') and not exists(select 1 from tw_identity.approval_output_releases x where x.submission_id=r.id) then allowed:=array_remove(allowed,'approve');end if;
 return jsonb_build_object('submission',tw_identity.data_submission_projection(r),'groupName',g.name,'metadataFields',v.metadata_fields,'workflow',st,'allowedCommands',to_jsonb(allowed));
end $$;
-- Do not grant until isolated integration validation, including output cleanup worker.
-- Retain existing authenticated staff detail; no grant for the new bridge.
revoke all on function tw_identity.data_staff_detail(uuid,uuid,uuid) from public,anon,tw_attachment_service,tw_attachment_cleanup;
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.service_output_command(uuid,jsonb),tw_identity.data_staff_detail(uuid,uuid,uuid) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('service_output_command','data_staff_detail') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='service_output_command' and p.provolatile='v') or (p.proname='data_staff_detail' and p.provolatile='s')))<>2 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='service_output_command') then raise exception 'D2 output command function inventory invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('service_output_command','data_staff_detail') loop
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') is distinct from (r='authenticated' and f.proname='data_staff_detail') then raise exception 'D2 output command function permission invalid: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c where c.oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass) and has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')) then raise exception 'D2 output command column access exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 output command relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 output command auth relation boundary failed';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE')) is distinct from array['attachment_bind_runtime','attachment_runtime_preflight','commit_verified_attachment','record_attachment_stored','service_attachment_read_target','service_claim_attachment','service_file_command','service_file_control','service_file_create','service_file_form','service_open_file_intake','service_reserve_attachment'] then raise exception 'D2 output command service allowlist invalid';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE')) is distinct from array['bound_storage_cleanup_target','finish_bound_storage_cleanup'] then raise exception 'D2 output command worker allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled) then raise exception 'D2 output command changed disabled gates';end if;
 begin
  perform tw_identity.service_output_command(null::uuid,'{"kind":"create","caseRevision":1}'::jsonb);
  raise exception 'D2 output command unauthorized create accepted';
 exception when insufficient_privilege then null;
 end;
 begin
  perform tw_identity.data_staff_detail(null::uuid,null::uuid,null::uuid);
  raise exception 'D2 output command unauthorized detail accepted';
 exception when insufficient_privilege then null;
 end;
end $guard$;
commit;
