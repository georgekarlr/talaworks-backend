-- Applicant draft page and full-set readiness in one stable database snapshot.
-- Candidate only; independent default-off gate.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled) then raise exception 'D2 draft page requires all eighteen gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 draft page requires restricted roles and no operational login';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('my_attachment_page','tw_d2_my_attachment_page')) or exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='draft_attachment_pages_enabled') then raise exception 'D2 draft page already exists';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.attachment_reservations'::regclass,'tw_identity.committed_attachments'::regclass,'tw_identity.attachment_transfer_attempts'::regclass,'tw_identity.attachment_rule_versions'::regclass,'tw_identity.attachment_destinations'::regclass,'tw_identity.group_attachment_plans'::regclass,'tw_identity.data_submissions'::regclass,'tw_identity.intake_rule_versions'::regclass) and relrowsecurity)<>8 then raise exception 'D2 draft page private tables invalid';end if;
 if (select count(*) from pg_index where indisvalid and indisready and indexrelid in ('tw_identity.attachment_reservations_slot'::regclass,'tw_identity.attachment_reservations_pkey'::regclass,'tw_identity.committed_attachments_reservation_id_key'::regclass,'tw_identity.attachment_transfer_attempts_pkey'::regclass,'tw_identity.attachment_rule_versions_pkey'::regclass))<>5 then raise exception 'D2 draft page indexes invalid';end if;
 if not has_schema_privilege('authenticated','tw_identity','USAGE') or not has_function_privilege('authenticated','tw_identity.my_attachment_status(uuid)','EXECUTE') then raise exception 'D2 draft page existing status boundary invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 draft page prerequisite service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 draft page prerequisite cleanup allowlist invalid';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column draft_attachment_pages_enabled boolean not null default false;
create function tw_identity.my_attachment_page(p_submission uuid,p_revision integer,p_after uuid,p_limit integer) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();r tw_identity.data_submissions%rowtype;v tw_identity.attachment_rule_versions%rowtype;summary jsonb;result jsonb;cleanup boolean;
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and draft_attachment_pages_enabled) then raise exception 'Draft pages unavailable' using errcode='42501';end if;
 if p_revision is null or p_revision<1 or p_limit is null or p_limit<1 or p_limit>100 then raise exception 'Invalid page request' using errcode='22023';end if;
 summary:=tw_identity.my_attachment_readiness(p_submission);
 if (summary->>'revision')::integer<>p_revision then raise exception 'Draft revision changed' using errcode='40001';end if;
 select * into strict r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft';
 select * into strict v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 cleanup:=exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled);
 with lookahead as materialized (
  select x.id as reservation_id,x.slot_id,x.expected_bytes,x.expected_mime,x.expires_at,x.cleanup_requested_at,
   t.reservation_id as transfer_id,t.state,c.id as attachment_id
  from tw_identity.attachment_reservations x
  left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id
  left join tw_identity.committed_attachments c on c.reservation_id=x.id
  where x.submission_id=r.id and x.applicant_id=a and x.released_at is null and (p_after is null or x.id>p_after)
  order by x.id limit p_limit+1
 ), visible as (select * from lookahead order by reservation_id limit p_limit)
 select jsonb_build_object('summary',summary,'slots',v.slots,'cleanupAvailable',cleanup,
  'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',x.reservation_id,'slotId',x.slot_id,'bytes',x.expected_bytes,'mime',x.expected_mime,
   'expiresAt',floor(extract(epoch from x.expires_at)*1000)::bigint,
   'status',case when x.cleanup_requested_at is not null then 'removal_pending' when x.attachment_id is not null and x.state='committed' then 'committed' when x.state in ('claimed','stored') then 'unconfirmed' when x.expires_at<=now() then 'expired' else 'reserved' end,
   'attachmentId',case when x.cleanup_requested_at is null and x.state='committed' then x.attachment_id else null end,
   'canRemove',cleanup and x.cleanup_requested_at is null and (x.transfer_id is null or x.state='committed' or (x.state='stored' and x.expires_at<=now()))) order by x.reservation_id) from visible x),'[]'::jsonb),
  'nextCursor',case when (select count(*) from lookahead)>p_limit then (select reservation_id from visible order by reservation_id desc limit 1) else null end)
 into result;
 return result;
end $$;
revoke all on function tw_identity.my_attachment_page(uuid,integer,uuid,integer) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
grant execute on function tw_identity.my_attachment_page(uuid,integer,uuid,integer) to authenticated;
create function public.tw_d2_my_attachment_page(p_submission uuid,p_revision integer,p_after uuid,p_limit integer) returns jsonb
language sql stable security invoker set search_path='' as $$
 select tw_identity.my_attachment_page(p_submission,p_revision,p_after,p_limit)
$$;
revoke all on function public.tw_d2_my_attachment_page(uuid,integer,uuid,integer) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
grant execute on function public.tw_d2_my_attachment_page(uuid,integer,uuid,integer) to authenticated;
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.my_attachment_page(uuid,integer,uuid,integer),public.tw_d2_my_attachment_page(uuid,integer,uuid,integer) from service_role';
 end if;
 if not exists(select 1 from pg_proc where oid='tw_identity.my_attachment_page(uuid,integer,uuid,integer)'::regprocedure and prosecdef and provolatile='s' and 'search_path=""'=any(proconfig)) or not exists(select 1 from pg_proc where oid='public.tw_d2_my_attachment_page(uuid,integer,uuid,integer)'::regprocedure and not prosecdef and provolatile='s' and 'search_path=""'=any(proconfig)) then raise exception 'D2 draft page function boundary invalid';end if;
 for f in select p.oid,p.proname from pg_proc p where p.oid in ('tw_identity.my_attachment_page(uuid,integer,uuid,integer)'::regprocedure,'public.tw_d2_my_attachment_page(uuid,integer,uuid,integer)'::regprocedure,'tw_identity.my_attachment_readiness(uuid)'::regprocedure) loop
  if exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid=f.oid and a.grantee=0 and a.privilege_type='EXECUTE') then raise exception 'D2 draft page PUBLIC ACL exposed';end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') is distinct from (r='authenticated' and f.proname<>'my_attachment_readiness') then raise exception 'D2 draft page ACL invalid: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(r,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 draft page private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and (has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_any_column_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) then raise exception 'D2 draft page Auth relation boundary failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>20 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_bind_runtime(jsonb)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_released_output_page(uuid,uuid,integer)'::regprocedure,'tw_identity.service_released_output_target(uuid,uuid)'::regprocedure,'tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_staff_output_page(uuid,integer,integer,boolean,uuid,integer)'::regprocedure,'tw_identity.service_staff_output_command(uuid,integer,jsonb)'::regprocedure,'tw_identity.service_reserve_output_attachment(uuid,uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_output_attachment(uuid,uuid,uuid,integer)'::regprocedure,'tw_identity.service_record_output_stored(uuid,uuid,uuid,uuid,uuid,text)'::regprocedure,'tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 draft page service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.bound_storage_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.finish_bound_storage_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure,'tw_identity.service_bound_output_cleanup_target(uuid,uuid,text,text)'::regprocedure,'tw_identity.service_finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text)'::regprocedure)) then raise exception 'D2 draft page cleanup allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled and not approval_output_downloads_enabled and not attachment_pages_enabled and not released_output_pages_enabled and not staff_output_pages_enabled and not staff_output_transfers_enabled and not staff_output_cleanup_worker_enabled and not draft_attachment_pages_enabled) then raise exception 'D2 draft page changed disabled gates';end if;
 if not exists(select 1 from information_schema.columns where table_schema='tw_identity' and table_name='data_intake_gate' and column_name='draft_attachment_pages_enabled' and data_type='boolean' and is_nullable='NO' and column_default='false') then raise exception 'D2 draft page default invalid';end if;
end $guard$;
-- Actor resolution precedes the gate. Test unauthenticated calls as the actual
-- authenticated database role without inserting any sessions or enabling gates.
set local role authenticated;
do $guard$
begin
 begin
  perform public.tw_d2_my_attachment_page(null::uuid,1,null::uuid,1);
  raise exception 'D2 draft page accepted unauthenticated request';
 exception when insufficient_privilege then null;
 end;
 begin
  perform tw_identity.my_attachment_page('70000000-0000-4000-8000-000000000001'::uuid,1,'70000000-0000-4000-8000-000000000002'::uuid,100);
  raise exception 'D2 draft page accepted unauthorized continuation';
 exception when insufficient_privilege then null;
 end;
 begin
  perform tw_identity.my_attachment_readiness(null::uuid);
  raise exception 'D2 draft page private readiness exposed';
 exception when insufficient_privilege then
  if SQLERRM not like 'permission denied for function my_attachment_readiness%' then raise;end if;
 end;
end $guard$;
reset role;
commit;
