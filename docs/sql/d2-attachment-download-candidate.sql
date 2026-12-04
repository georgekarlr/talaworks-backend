-- After cleanup worker candidate. No live migration. Read-only confirmed submissions.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled) then raise exception 'D2 downloads require all six existing gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 then raise exception 'D2 downloads require restricted transfer and cleanup roles';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='tw_identity' and p.proname in ('attachment_read_scope','submitted_attachment_list','service_attachment_read_target')) or (n.nspname='public' and p.proname='tw_d2_submitted_attachments')) then raise exception 'D2 download objects already exist';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column attachment_downloads_enabled boolean not null default false;
create function tw_identity.attachment_read_scope(p_submission uuid) returns tw_identity.data_submissions
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; role_name text;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_downloads_enabled) then raise exception 'Downloads unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and status='submitted';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 if r.applicant_id<>a then
  role_name:=tw_identity.data_staff_role(r.org_id,r.group_id,a);
  if role_name is null or role_name not in ('Owner','Manager','Processor','Approver','Viewer') then raise exception 'Access denied' using errcode='42501';end if;
 end if;
 return r;
end $$;
create function tw_identity.submitted_attachment_list(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare r tw_identity.data_submissions%rowtype;
begin
 r:=tw_identity.attachment_read_scope(p_submission);
 return jsonb_build_object('submissionId',r.id,'items',coalesce((select jsonb_agg(jsonb_build_object('attachmentId',c.id,'slotId',x.slot_id,'label',f.value->>'label','bytes',x.expected_bytes,'mime',x.expected_mime) order by x.created_at,x.id)
 from tw_identity.attachment_reservations x join tw_identity.committed_attachments c on c.reservation_id=x.id
 join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id and t.state='committed'
 join tw_identity.attachment_rule_versions v on v.org_id=x.org_id and v.group_id=x.group_id and v.rule_version=x.rule_version and v.destination_id=x.destination_id
 join tw_identity.attachment_destinations d on d.id=x.destination_id and d.mode='talaworks_managed' and d.enabled and d.verified_at is not null
 cross join lateral jsonb_array_elements(v.slots) f(value)
 where x.submission_id=r.id and x.org_id=r.org_id and x.group_id=r.group_id and x.applicant_id=r.applicant_id and x.rule_version=r.rule_version and x.released_at is null and x.cleanup_requested_at is null and (f.value->>'slotId')::uuid=x.slot_id),'[]'::jsonb));
end $$;
create function tw_identity.service_attachment_read_target(p_submission uuid,p_attachment uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare r tw_identity.data_submissions%rowtype; result jsonb;
begin
 r:=tw_identity.attachment_read_scope(p_submission);
 select jsonb_build_object('submissionId',r.id,'attachmentId',c.id,'destinationId',x.destination_id,'objectId',x.object_id,'generation',t.generation,'bytes',x.expected_bytes,'sha256',x.expected_sha256,'mime',x.expected_mime) into result
 from tw_identity.attachment_reservations x join tw_identity.committed_attachments c on c.reservation_id=x.id
 join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id and t.state='committed'
 join tw_identity.attachment_rule_versions v on v.org_id=x.org_id and v.group_id=x.group_id and v.rule_version=x.rule_version and v.destination_id=x.destination_id
 join tw_identity.attachment_destinations d on d.id=x.destination_id and d.mode='talaworks_managed' and d.enabled and d.verified_at is not null
 where c.id=p_attachment and x.submission_id=r.id and x.org_id=r.org_id and x.group_id=r.group_id and x.applicant_id=r.applicant_id and x.rule_version=r.rule_version and x.released_at is null and x.cleanup_requested_at is null;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 return result;
end $$;
revoke all on function tw_identity.attachment_read_scope(uuid),tw_identity.submitted_attachment_list(uuid),tw_identity.service_attachment_read_target(uuid,uuid) from public,anon,authenticated,tw_attachment_cleanup,tw_attachment_service;
grant execute on function tw_identity.submitted_attachment_list(uuid) to authenticated;
grant execute on function tw_identity.service_attachment_read_target(uuid,uuid) to tw_attachment_service;
create function public.tw_d2_submitted_attachments(p_submission uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.submitted_attachment_list(p_submission)$$;
revoke all on function public.tw_d2_submitted_attachments(uuid) from public,anon,authenticated;
grant execute on function public.tw_d2_submitted_attachments(uuid) to authenticated;
-- Only the authorized service may resolve private storage coordinates.
revoke all on function public.tw_d2_submitted_attachments(uuid) from tw_attachment_service,tw_attachment_cleanup;
do $guard$
declare r text; f record; auth_allowed boolean; transfer_allowed boolean;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.attachment_read_scope(uuid),tw_identity.submitted_attachment_list(uuid),tw_identity.service_attachment_read_target(uuid,uuid),public.tw_d2_submitted_attachments(uuid) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='tw_identity' and p.proname in ('attachment_read_scope','submitted_attachment_list','service_attachment_read_target')) or (n.nspname='public' and p.proname='tw_d2_submitted_attachments'))<>4 then raise exception 'D2 download function inventory invalid';end if;
 for f in select p.oid,p.proname,p.prosecdef,n.nspname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='tw_identity' and p.proname in ('attachment_read_scope','submitted_attachment_list','service_attachment_read_target')) or (n.nspname='public' and p.proname='tw_d2_submitted_attachments') loop
  auth_allowed:=f.proname in ('submitted_attachment_list','tw_d2_submitted_attachments');
  transfer_allowed:=f.proname='service_attachment_read_target';
  if f.prosecdef<>(f.nspname='tw_identity') or has_function_privilege('anon',f.oid,'EXECUTE') or has_function_privilege('authenticated',f.oid,'EXECUTE')<>auth_allowed or has_function_privilege('tw_attachment_service',f.oid,'EXECUTE')<>transfer_allowed or has_function_privilege('tw_attachment_cleanup',f.oid,'EXECUTE') then raise exception 'D2 download function boundary failed: %',f.proname;end if;
  if exists(select 1 from pg_roles where rolname='service_role') then
   if has_function_privilege('service_role',f.oid,'EXECUTE') then raise exception 'D2 download service_role boundary failed: %',f.proname;end if;
  end if;
 end loop;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>5 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure)) then raise exception 'D2 download transfer role allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>2 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_cleanup_target(uuid)'::regprocedure,'tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text)'::regprocedure)) then raise exception 'D2 download cleanup role allowlist invalid';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 download private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled) then raise exception 'D2 downloads require all seven gates disabled';end if;
end $guard$;
commit;
