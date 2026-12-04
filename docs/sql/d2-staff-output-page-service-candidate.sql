-- Bounded staff management candidate: only narrow wrappers are granted.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled) then raise exception 'D2 staff service requires all fifteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 staff service requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('require_staff_output_runtime','service_staff_output_page','service_staff_output_command')) or exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='staff_output_pages_enabled') then raise exception 'D2 staff service objects already exist';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass) and relrowsecurity)<>4 then raise exception 'D2 staff service requires private output tables';end if;
 if not has_schema_privilege('tw_attachment_service','tw_identity','USAGE') or has_schema_privilege('tw_attachment_service','tw_identity','CREATE') then raise exception 'D2 staff service schema privileges invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>14 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure)) then raise exception 'D2 staff service prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and ((t.tgname='freeze_released_draft' and t.tgrelid='tw_identity.approval_output_drafts'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=27) or (t.tgname='freeze_released_reservation' and t.tgrelid='tw_identity.approval_output_reservations'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=31) or (t.tgname='output_release_immutable' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_immutable()'::regprocedure and t.tgtype=27) or (t.tgname='validate_output_release_insert' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_insert()'::regprocedure and t.tgtype=7) or (t.tgname='approval_output_release_boundary' and t.tgrelid='tw_identity.data_case_workflow'::regclass and t.tgfoid='tw_identity.guard_approval_output_decision()'::regprocedure and t.tgtype=23) or (t.tgname='approval_output_rule_immutable' and t.tgrelid='tw_identity.approval_output_rule_versions'::regclass and t.tgfoid='tw_identity.guard_approval_output_rule()'::regprocedure and t.tgtype=31)))<>6 then raise exception 'D2 staff service release guards invalid';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column staff_output_pages_enabled boolean not null default false;
create function tw_identity.require_staff_output_runtime() returns void
language plpgsql stable security definer set search_path='' as $$
declare ids uuid[];
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and staff_output_pages_enabled and approval_output_enabled) then raise exception 'Staff output unavailable' using errcode='42501';end if;
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then raise exception 'Access denied' using errcode='42501';end if;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m;
 if not tw_identity.attachment_runtime_preflight(ids) then raise exception 'Output runtime unavailable' using errcode='42501';end if;
end $$;
-- Discovery is first page only; subsequent pages must bind the observed draft revision.
create function tw_identity.service_staff_output_page(p_submission uuid,p_case_revision integer,p_draft_revision integer,p_discover boolean,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare summary jsonb;
begin
 perform tw_identity.require_staff_output_runtime();
 if p_discover is null or (p_discover and (p_after is not null or p_draft_revision is not null)) or (p_after is not null and p_draft_revision is null) then raise exception 'Invalid page request' using errcode='22023';end if;
 if p_discover then
  summary:=tw_identity.staff_output_readiness(p_submission);
  p_draft_revision:=(summary->>'revision')::integer;
 end if;
 return tw_identity.staff_output_page(p_submission,p_case_revision,p_draft_revision,p_after,p_limit);
end $$;
-- Do not invoke the legacy unbounded staff_output_status or service_output_command.
create function tw_identity.service_staff_output_command(p_submission uuid,p_case_revision integer,p_command jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();s tw_identity.data_submissions%rowtype;d tw_identity.approval_output_drafts%rowtype;k text;keys text[];role_name text;expected integer;released boolean;reservation uuid;
begin
 perform tw_identity.require_staff_output_runtime();
 perform tw_identity.require_data_processing();
 if p_case_revision is null or p_case_revision not between 1 and 2147483646 or p_command is null or jsonb_typeof(p_command)<>'object' then raise exception 'Invalid command' using errcode='22023';end if;
 k:=p_command->>'kind';
 select array_agg(x order by x) into keys from jsonb_object_keys(p_command) x;
 if k='create' then
  if keys is distinct from array['caseRevision','kind'] then raise exception 'Invalid command' using errcode='22023';end if;
 elsif k='take_over' then
  if keys is distinct from array['caseRevision','confirm','draftId','kind','revision'] then raise exception 'Invalid command' using errcode='22023';end if;
 elsif k='remove' then
  if keys is distinct from array['confirm','draftId','kind','reservationId','revision'] then raise exception 'Invalid command' using errcode='22023';end if;
 elsif k='approve_release' then
  if keys is distinct from array['caseRevision','confirm','draftId','kind','reason','revision'] or jsonb_typeof(p_command->'reason') is distinct from 'string' or length(btrim(p_command->>'reason')) not between 1 and 1000 then raise exception 'Invalid command' using errcode='22023';end if;
 else raise exception 'Invalid command' using errcode='22023';end if;
 if k<>'remove' and (jsonb_typeof(p_command->'caseRevision') is distinct from 'number' or (p_command->>'caseRevision') !~ '^[1-9][0-9]{0,9}$' or (p_command->>'caseRevision')::numeric<>p_case_revision) then raise exception 'Invalid case revision' using errcode='22023';end if;
 if k<>'create' then
  if p_command->'confirm' is distinct from 'true'::jsonb or jsonb_typeof(p_command->'draftId') is distinct from 'string' or (p_command->>'draftId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or jsonb_typeof(p_command->'revision') is distinct from 'number' or (p_command->>'revision') !~ '^[1-9][0-9]{0,9}$' or (p_command->>'revision')::numeric not between 1 and 2147483646 then raise exception 'Invalid command scope' using errcode='22023';end if;
  expected:=(p_command->>'revision')::integer;
 end if;
 if k='remove' then
  if jsonb_typeof(p_command->'reservationId') is distinct from 'string' or (p_command->>'reservationId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'Invalid reservation' using errcode='22023';end if;
  reservation:=(p_command->>'reservationId')::uuid;
 end if;
 select * into s from tw_identity.data_submissions where id=p_submission and status='submitted';
 if not found or a is null or s.applicant_id=a then raise exception 'Access denied' using errcode='42501';end if;
 -- Match existing lock order; current role and case revision checked after locks.
 perform 1 from tw_identity.organizations where id=s.org_id for update;
 perform 1 from tw_identity.groups where id=s.group_id and org_id=s.org_id for update;
 select * into strict s from tw_identity.data_submissions where id=p_submission and status='submitted' for update;
 role_name:=tw_identity.data_staff_role(s.org_id,s.group_id,a);
 if role_name is null or role_name not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 if s.revision<>p_case_revision then raise exception 'Case revision conflict' using errcode='40001';end if;
 if k='create' then
  perform tw_identity.create_output_draft(s.id,p_case_revision);
 else
  select * into d from tw_identity.approval_output_drafts where id=(p_command->>'draftId')::uuid and submission_id=s.id;
  if not found then raise exception 'Access denied' using errcode='42501';end if;
  case k
   when 'take_over' then perform tw_identity.take_over_output_draft(d.id,p_case_revision,expected,true);
   when 'remove' then perform tw_identity.request_output_cleanup(d.id,reservation,expected);
   when 'approve_release' then perform tw_identity.approve_and_release_output(d.id,p_case_revision,expected,btrim(p_command->>'reason'),true);
  end case;
 end if;
 select * into strict s from tw_identity.data_submissions where id=p_submission;
 select * into strict d from tw_identity.approval_output_drafts where submission_id=s.id;
 released:=exists(select 1 from tw_identity.approval_output_releases where submission_id=s.id);
 return jsonb_build_object('kind',k,'submissionId',s.id,'caseRevision',s.revision,'draftId',d.id,'revision',d.revision,'released',released);
end $$;
revoke all on function tw_identity.require_staff_output_runtime(),tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer),tw_identity.service_staff_output_command(uuid,integer,jsonb) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
grant execute on function tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer),tw_identity.service_staff_output_command(uuid,integer,jsonb) to tw_attachment_service;
-- Only the two gated wrappers are granted; never expose underlying mutation helpers.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.require_staff_output_runtime(),tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer),tw_identity.service_staff_output_command(uuid,integer,jsonb) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_staff_output_runtime','service_staff_output_page','service_staff_output_command') and p.prosecdef and 'search_path=""'=any(p.proconfig) and ((p.proname='service_staff_output_command' and p.provolatile='v') or (p.proname<>'service_staff_output_command' and p.provolatile='s')))<>3 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('require_staff_output_runtime','service_staff_output_page','service_staff_output_command')) then raise exception 'D2 staff service function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_staff_output_runtime','service_staff_output_page','service_staff_output_command','staff_output_page','staff_output_readiness','staff_output_status','service_output_command','create_output_draft','take_over_output_draft','request_output_cleanup','approve_and_release_output','output_ready_for_release') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 staff service public ACL exposed: %',f.proname;end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') is distinct from (r='tw_attachment_service' and f.proname in ('service_staff_output_page','service_staff_output_command')) then raise exception 'D2 staff service function permission invalid: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c where c.oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass,'tw_identity.data_intake_gate'::regclass) and has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')) then raise exception 'D2 staff service column access exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 staff service relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 staff service auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>16 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure)) then raise exception 'D2 staff service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>2 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 staff service cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled) then raise exception 'D2 staff service requires all sixteen gates disabled';end if;
 if not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='staff_output_pages_enabled' and data_type='boolean' and is_nullable='NO' and column_default='false') then raise exception 'D2 staff service gate default invalid';end if;
 -- Migration-owner negative tests; real restricted-login integration is separate.
 begin
  perform tw_identity.require_staff_output_runtime();
  raise exception 'D2 staff runtime accepted while disabled';
 exception when insufficient_privilege then
  if SQLERRM<>'Staff output unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.service_staff_output_page(null::uuid,1,null::integer,true,null::uuid,1);
  raise exception 'D2 staff page accepted while disabled';
 exception when insufficient_privilege then
  if SQLERRM<>'Staff output unavailable' then raise;end if;
 end;
 begin
  perform tw_identity.service_staff_output_command(null::uuid,1,'{"kind":"create","caseRevision":1}'::jsonb);
  raise exception 'D2 staff command accepted while disabled';
 exception when insufficient_privilege then
  if SQLERRM not in ('Staff output unavailable','Verified session required') then raise;end if;
 end;
end $guard$;
commit;
