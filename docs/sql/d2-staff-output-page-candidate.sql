-- Private staff page. Keep command and cleanup entry points ungranted.
-- Same snapshot as the complete staff readiness calculation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled) then raise exception 'D2 staff page requires all fifteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 staff page requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname='staff_output_page') then raise exception 'D2 staff page already exists';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass) and relrowsecurity)<>4 then raise exception 'D2 staff page requires private output tables';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and ((t.tgname='freeze_released_draft' and t.tgrelid='tw_identity.approval_output_drafts'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=27) or (t.tgname='freeze_released_reservation' and t.tgrelid='tw_identity.approval_output_reservations'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=31) or (t.tgname='output_release_immutable' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_immutable()'::regprocedure and t.tgtype=27) or (t.tgname='validate_output_release_insert' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_insert()'::regprocedure and t.tgtype=7) or (t.tgname='approval_output_release_boundary' and t.tgrelid='tw_identity.data_case_workflow'::regclass and t.tgfoid='tw_identity.guard_approval_output_decision()'::regprocedure and t.tgtype=23) or (t.tgname='approval_output_rule_immutable' and t.tgrelid='tw_identity.approval_output_rule_versions'::regclass and t.tgfoid='tw_identity.guard_approval_output_rule()'::regprocedure and t.tgtype=31)))<>6 then raise exception 'D2 staff page release guards invalid';end if;
 if (select count(*) from pg_index where indisvalid and indisready and indexrelid in ('tw_identity.approval_output_drafts_submission_id_key'::regclass,'tw_identity.approval_output_reservations_pkey'::regclass,'tw_identity.approval_output_reservations_draft_id_request_key_key'::regclass,'tw_identity.approval_output_rule_versions_pkey'::regclass))<>4 then raise exception 'D2 staff page indexes invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>14 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure)) then raise exception 'D2 staff page prerequisite service allowlist invalid';end if;
end $guard$;
create function tw_identity.staff_output_page(p_submission uuid,p_case_revision integer,p_draft_revision integer,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();s tw_identity.data_submissions%rowtype;v tw_identity.approval_output_rule_versions%rowtype;d tw_identity.approval_output_drafts%rowtype;
 summary jsonb; result jsonb;role_name text;can_manage boolean;cleanup boolean;editable boolean;commands text[]:='{}';
begin
 if p_case_revision is null or p_case_revision<1 or (p_draft_revision is not null and p_draft_revision<1) or p_limit is null or p_limit<1 or p_limit>100 then raise exception 'Invalid page request' using errcode='22023';end if;
 summary:=tw_identity.staff_output_readiness(p_submission);
 if (summary->>'caseRevision')::integer is distinct from p_case_revision or (summary->>'revision')::integer is distinct from p_draft_revision then raise exception 'Output revision changed' using errcode='40001';end if;
 if summary->>'policy'='status_only' then
  return jsonb_build_object('summary',summary,'slots','[]'::jsonb,'items','[]'::jsonb,'allowedCommands','[]'::jsonb,'nextCursor',null);
 end if;
 select * into strict s from tw_identity.data_submissions where id=p_submission and status='submitted';
 select * into strict v from tw_identity.approval_output_rule_versions where org_id=s.org_id and group_id=s.group_id and rule_version=s.rule_version;
 select * into d from tw_identity.approval_output_drafts where submission_id=s.id;
 role_name:=tw_identity.data_staff_role(s.org_id,s.group_id,a);
 cleanup:=exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled);
 can_manage:=coalesce(not (summary->>'released')::boolean and d.id is not null and (role_name in ('Owner','Manager') or d.author_id=a),false);
 editable:=coalesce(not (summary->>'released')::boolean and tw_identity.configured_destination_accepts_new_files(v.destination_id)
  and exists(select 1 from tw_identity.groups g where g.id=s.group_id and g.org_id=s.org_id and g.status<>'archived')
  and exists(select 1 from tw_identity.data_case_workflow w where w.submission_id=s.id and w.state='in_review'),false);
 if d.id is null then
  if editable then commands:=array['create'];end if;
 else
  if editable and d.author_id=a and d.case_revision=s.revision then commands:=array_append(commands,'reserve');end if;
  if editable and role_name in ('Owner','Manager') and (summary->>'activeCount')::bigint=0 then commands:=array_append(commands,'take_over');end if;
  if (summary->>'canReviewRelease')::boolean then commands:=array_append(commands,'approve_release');end if;
 end if;
 with lookahead as materialized (
  select r.id,r.slot_id,r.expected_bytes,r.expected_mime,r.cleanup_key,r.committed_at,r.attempt_id,r.expires_at
  from tw_identity.approval_output_reservations r where r.draft_id=d.id and r.released_at is null and (p_after is null or r.id>p_after)
  order by r.id limit p_limit+1
 ), visible as (select * from lookahead order by id limit p_limit)
 select jsonb_build_object('summary',summary,'slots',v.slots,'allowedCommands',to_jsonb(commands),
  'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',r.id,'slotId',r.slot_id,'bytes',r.expected_bytes,'mime',r.expected_mime,
   'status',case when r.cleanup_key is not null then 'removal_pending' when r.committed_at is not null then 'committed' when r.attempt_id is not null then 'unconfirmed' when r.expires_at<=now() then 'expired' else 'reserved' end,
   'canRemove',can_manage and cleanup and r.cleanup_key is null) order by r.id) from visible r),'[]'::jsonb),
  'nextCursor',case when (select count(*) from lookahead)>p_limit then (select id from visible order by id desc limit 1) else null end)
 into result;
 return result;
end $$;
revoke all on function tw_identity.staff_output_page(uuid,integer,integer,uuid,integer) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Page and readiness remain internal; command execution is independently authorized.
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.staff_output_page(uuid,integer,integer,uuid,integer) from service_role';
 end if;
 if not exists(select 1 from pg_proc where oid='tw_identity.staff_output_page(uuid,integer,integer,uuid,integer)'::regprocedure and prosecdef and provolatile='s' and 'search_path=""'=any(proconfig)) or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='staff_output_page') then raise exception 'D2 staff page function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('staff_output_page','staff_output_readiness','staff_output_status','output_ready_for_release','approve_and_release_output') loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 staff page public ACL exposed: %',f.proname;end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 staff page function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c where c.oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass,'tw_identity.approval_output_releases'::regclass,'tw_identity.data_intake_gate'::regclass) and has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES')) then raise exception 'D2 staff page column access exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 staff page relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 staff page auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>14 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure)) then raise exception 'D2 staff page service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>2 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 staff page cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled) then raise exception 'D2 staff page changed disabled gates';end if;
 begin
  perform tw_identity.staff_output_page(null::uuid,1,null::integer,null::uuid,1);
  raise exception 'D2 staff page unauthorized initial request accepted';
 exception when insufficient_privilege then null;
 end;
 begin
  perform tw_identity.staff_output_page('70000000-0000-4000-8000-000000000001'::uuid,1,1,'70000000-0000-4000-8000-000000000002'::uuid,100);
  raise exception 'D2 staff page unauthorized continuation accepted';
 exception when insufficient_privilege then null;
 end;
end $guard$;
commit;
