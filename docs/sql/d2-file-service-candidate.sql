-- After D2.8. Private service-only file routes. All runtime/lifecycle gates still false.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled) then raise exception 'D2 file service requires all eight gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname='tw_attachment_api_login') then raise exception 'D2 file service requires restricted roles and no operational login';end if;
 if to_regprocedure('tw_identity.attachment_runtime_preflight(uuid[])') is null or not has_function_privilege('tw_attachment_service','tw_identity.attachment_runtime_preflight(uuid[])','EXECUTE') then raise exception 'D2 runtime preflight prerequisite missing';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('service_file_control','service_open_file_intake','require_configured_file_rule','service_file_form','service_file_create','service_file_command')) then raise exception 'D2 file service objects already exist';end if;
end $guard$;
create or replace function tw_identity.data_intake_control(p_org uuid,p_group uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g jsonb; s tw_identity.group_intake_settings%rowtype; v tw_identity.intake_rule_versions%rowtype; ready boolean;
begin
 perform tw_identity.require_data_processing();
 g:=tw_identity.group_directory_summary(p_org,p_group,a);
 if g->>'myRole' not in ('Owner','Manager') then raise exception 'Access denied' using errcode='42501';end if;
 select * into s from tw_identity.group_intake_settings where org_id=p_org and group_id=p_group;
 select * into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group order by version desc limit 1;
 ready:=coalesce(v.version is not null and v.instructions=s.instructions and v.metadata_fields=s.metadata_fields and jsonb_array_length(s.metadata_fields)>0 and
 (s.eligibility_mode='open_authenticated' or exists(select 1 from tw_identity.group_applicants x join tw_identity.principals p on p.id=x.principal_id join auth.users u on u.id=p.id join tw_identity.identities i on i.principal_id=p.id
 where x.org_id=p_org and x.group_id=p_group and p.state='active' and u.email_confirmed_at is not null and not u.is_anonymous and u.email is not null and (u.banned_until is null or u.banned_until<now()) and i.kind='native_tala' and i.issuer='talaworks://auth' and i.subject=p.id::text and i.status='active')),false);
 ready:=ready and not exists(select 1 from tw_identity.group_attachment_plans where org_id=p_org and group_id=p_group and mode<>'none');
 ready:=ready and not exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version);
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,'status',g->>'status','publishedVersion',v.version,
 'repeatPolicy',v.repeat_policy,'intakeMode',case when exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version) or exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=p_org and p.group_id=p_group and p.mode<>'none') then 'files' else 'data_only' end,'canOpen',g->>'status'='paused' and ready,'canPause',g->>'status'='active');
end $$;



create function tw_identity.service_file_control(p_org uuid,p_group uuid,p_destinations uuid[]) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); g jsonb; s tw_identity.group_intake_settings%rowtype; v tw_identity.intake_rule_versions%rowtype; ready boolean;
begin
 perform tw_identity.require_file_lifecycle();
 if not tw_identity.attachment_runtime_preflight(p_destinations) then raise exception 'Runtime unavailable' using errcode='42501';end if;
 g:=tw_identity.group_directory_summary(p_org,p_group,a);
 if g->>'myRole' not in ('Owner','Manager') then raise exception 'Access denied' using errcode='42501';end if;
 select * into s from tw_identity.group_intake_settings where org_id=p_org and group_id=p_group;
 select * into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group order by version desc limit 1;
 ready:=coalesce(v.version is not null and v.instructions=s.instructions and v.metadata_fields=s.metadata_fields and jsonb_array_length(s.metadata_fields)>0 and
 (s.eligibility_mode='open_authenticated' or exists(select 1 from tw_identity.group_applicants x join tw_identity.principals p on p.id=x.principal_id join auth.users u on u.id=p.id join tw_identity.identities i on i.principal_id=p.id
 where x.org_id=p_org and x.group_id=p_group and p.state='active' and u.email_confirmed_at is not null and not u.is_anonymous and u.email is not null and (u.banned_until is null or u.banned_until<now()) and i.kind='native_tala' and i.issuer='talaworks://auth' and i.subject=p.id::text and i.status='active')),false);
 ready:=ready and exists(select 1 from tw_identity.attachment_rule_versions x join tw_identity.group_attachment_plans p on p.org_id=x.org_id and p.group_id=x.group_id and p.mode=x.mode and p.destination_id=x.destination_id and p.slots=x.slots
 join tw_identity.attachment_destinations d on d.org_id=x.org_id and d.group_id=x.group_id and d.id=x.destination_id and d.mode=x.mode
 where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version and x.mode='talaworks_managed' and d.enabled and d.verified_at is not null and d.id=any(p_destinations)
 and d.quota_bytes>coalesce((select sum(y.expected_bytes) from tw_identity.attachment_reservations y where y.destination_id=d.id and y.released_at is null),0));
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,'status',g->>'status','publishedVersion',v.version,
 'repeatPolicy',v.repeat_policy,'intakeMode','files','canOpen',g->>'myRole'='Owner' and g->>'status'='paused' and ready,'canPause',false);
end $$;



-- Owner only; normal D1 pause remains available even if the file runtime is down.
create function tw_identity.service_open_file_intake(p_org uuid,p_group uuid,p_revision integer,p_confirm boolean,p_destinations uuid[]) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); c jsonb;
begin
 perform tw_identity.group_directory_lock(p_org,a);
 perform 1 from tw_identity.groups where org_id=p_org and id=p_group for update;
 c:=tw_identity.service_file_control(p_org,p_group,p_destinations);
 if p_confirm is distinct from true then raise exception 'Confirmation required' using errcode='22023';end if;
 if p_revision is null or p_revision<>(c->>'revision')::integer then raise exception 'Revision conflict' using errcode='40001';end if;
 if not (c->>'canOpen')::boolean then raise exception 'File intake unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations d join tw_identity.attachment_rule_versions x on x.destination_id=d.id
 where x.org_id=p_org and x.group_id=p_group and x.rule_version=(c->>'publishedVersion')::int and d.id=any(p_destinations) and d.enabled for update of d;
 if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 c:=tw_identity.service_file_control(p_org,p_group,p_destinations);
 if not (c->>'canOpen')::boolean then raise exception 'File intake unavailable' using errcode='42501';end if;
 update tw_identity.groups set status='active',revision=revision+1 where org_id=p_org and id=p_group;
 insert into tw_identity.audit(actor_id,org_id,event,target_id,group_revision) values(a,p_org,'file_intake_open',p_group,p_revision+1);
 return tw_identity.service_file_control(p_org,p_group,p_destinations);
end $$;
create function tw_identity.require_configured_file_rule(p_org uuid,p_group uuid,p_version integer,p_destinations uuid[]) returns void
language plpgsql stable security definer set search_path='' as $$
begin
 perform tw_identity.require_file_lifecycle();
 if not tw_identity.attachment_runtime_preflight(p_destinations) or not exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=p_version and x.mode='talaworks_managed' and x.destination_id=any(p_destinations)) then raise exception 'File runtime unavailable' using errcode='42501';end if;
end $$;
create function tw_identity.service_file_form(p_org uuid,p_group uuid,p_destinations uuid[]) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare r jsonb;
begin
 r:=tw_identity.file_form(p_org,p_group);
 perform tw_identity.require_configured_file_rule(p_org,p_group,(r->>'version')::int,p_destinations);
 return r;
end $$;
create function tw_identity.service_file_create(p_org uuid,p_group uuid,p_version integer,p_key uuid,p_destinations uuid[]) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r jsonb;
begin
 perform tw_identity.require_configured_file_rule(p_org,p_group,p_version,p_destinations);
 r:=tw_identity.file_create_draft(p_org,p_group,p_version,p_key);
 return r;
end $$;
create function tw_identity.service_file_command(p_id uuid,p_revision integer,p_command text,p_values jsonb,p_destinations uuid[]) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype;
begin
 select * into r from tw_identity.data_submissions where id=p_id and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform tw_identity.require_configured_file_rule(r.org_id,r.group_id,r.rule_version,p_destinations);
 return tw_identity.file_draft_command(p_id,p_revision,p_command,p_values);
end $$;
-- Persisted mode inferred exclusively from immutable rule snapshot; not browser selected.
create or replace function tw_identity.data_submission_projection(p_row tw_identity.data_submissions) returns jsonb
language sql stable set search_path='' as $$
 select jsonb_build_object('submissionId',p_row.id,'organizationId',p_row.org_id,'groupId',p_row.group_id,
 'ruleVersion',p_row.rule_version,'revision',p_row.revision,'status',p_row.status,'values',p_row.metadata_values,
 'createdAt',p_row.created_at,'updatedAt',p_row.updated_at,'submittedAt',p_row.submitted_at,'receiptId',p_row.receipt_id,
 'intakeMode',case when exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=p_row.org_id and x.group_id=p_row.group_id and x.rule_version=p_row.rule_version) then 'files' else 'data_only' end)
$$;
revoke all on function tw_identity.service_file_control(uuid,uuid,uuid[]),tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[]),tw_identity.require_configured_file_rule(uuid,uuid,integer,uuid[]),tw_identity.service_file_form(uuid,uuid,uuid[]),tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[]),tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[]) from public,anon,authenticated,tw_attachment_cleanup;
grant execute on function tw_identity.service_file_control(uuid,uuid,uuid[]),tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[]),tw_identity.service_file_form(uuid,uuid,uuid[]),tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[]),tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[]) to tw_attachment_service;
-- New transfers require file lifecycle to remain enabled. Existing cleanup/status/download are separate.
create or replace function tw_identity.service_reserve_attachment(p_submission uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;
begin
 perform tw_identity.require_file_lifecycle();
 r:=tw_identity.reserve_attachment(p_submission,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 if not exists(select 1 from tw_identity.attachment_destinations where id=r.destination_id and mode='talaworks_managed') then raise exception 'Managed transfer unavailable' using errcode='42501';end if;
 if exists(select 1 from tw_identity.attachment_transfer_attempts where reservation_id=r.id) then raise exception 'Read status before retrying' using errcode='40001';end if;
 return jsonb_build_object('reservationId',r.id,'submissionId',r.submission_id,'slotId',r.slot_id,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint,'bytes',r.expected_bytes,'mime',r.expected_mime);
end $$;
create or replace function tw_identity.service_claim_attachment(p_submission uuid,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;
begin
 perform tw_identity.require_file_lifecycle();
 r:=tw_identity.attachment_transfer_context(p_res,p_revision);
 if r.submission_id is distinct from p_submission or not exists(select 1 from tw_identity.attachment_destinations where id=r.destination_id and mode='talaworks_managed') then raise exception 'Access denied' using errcode='42501';end if;
 return tw_identity.claim_attachment_transfer(p_res,p_revision);
end $$;
-- No public RPCs; file lifecycle cannot bypass backend. No gate update.
-- Preserve existing data-only access and the restricted service boundary.
revoke all on function tw_identity.data_intake_control(uuid,uuid),tw_identity.data_submission_projection(tw_identity.data_submissions),tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.service_file_control(uuid,uuid,uuid[]),tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[]),tw_identity.require_configured_file_rule(uuid,uuid,integer,uuid[]),tw_identity.service_file_form(uuid,uuid,uuid[]),tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[]),tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[]) from public,anon,tw_attachment_cleanup;
revoke all on function tw_identity.data_submission_projection(tw_identity.data_submissions),tw_identity.require_configured_file_rule(uuid,uuid,integer,uuid[]) from tw_attachment_service;
do $guard$
declare r text; f record; auth_allowed boolean; service_allowed boolean;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.data_intake_control(uuid,uuid),tw_identity.data_submission_projection(tw_identity.data_submissions),tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.service_file_control(uuid,uuid,uuid[]),tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[]),tw_identity.require_configured_file_rule(uuid,uuid,integer,uuid[]),tw_identity.service_file_form(uuid,uuid,uuid[]),tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[]),tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[]) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('data_intake_control','data_submission_projection','service_reserve_attachment','service_claim_attachment','service_file_control','service_open_file_intake','require_configured_file_rule','service_file_form','service_file_create','service_file_command'))<>10 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('service_file_control','service_open_file_intake','require_configured_file_rule','service_file_form','service_file_create','service_file_command')) then raise exception 'D2 file service function inventory invalid';end if;
 for f in select p.oid,p.proname,p.prosecdef from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('data_intake_control','data_submission_projection','service_reserve_attachment','service_claim_attachment','service_file_control','service_open_file_intake','require_configured_file_rule','service_file_form','service_file_create','service_file_command') loop
  auth_allowed:=f.proname='data_intake_control';
  service_allowed:=f.proname in ('service_reserve_attachment','service_claim_attachment','service_file_control','service_open_file_intake','service_file_form','service_file_create','service_file_command');
  if f.prosecdef<>(f.proname<>'data_submission_projection') or has_function_privilege('anon',f.oid,'EXECUTE') or has_function_privilege('authenticated',f.oid,'EXECUTE')<>auth_allowed or has_function_privilege('tw_attachment_service',f.oid,'EXECUTE')<>service_allowed or has_function_privilege('tw_attachment_cleanup',f.oid,'EXECUTE') then raise exception 'D2 file service function boundary failed: %',f.proname;end if;
  if exists(select 1 from pg_roles where rolname='service_role') then
   if has_function_privilege('service_role',f.oid,'EXECUTE') then raise exception 'D2 file service service_role boundary failed: %',f.proname;end if;
  end if;
 end loop;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>11 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure,'tw_identity.service_attachment_read_target(uuid,uuid)'::regprocedure,'tw_identity.attachment_runtime_preflight(uuid[])'::regprocedure,'tw_identity.service_file_control(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_open_file_intake(uuid,uuid,integer,boolean,uuid[])'::regprocedure,'tw_identity.service_file_form(uuid,uuid,uuid[])'::regprocedure,'tw_identity.service_file_create(uuid,uuid,integer,uuid,uuid[])'::regprocedure,'tw_identity.service_file_command(uuid,integer,text,jsonb,uuid[])'::regprocedure)) then raise exception 'D2 file service allowlist invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE'))<>2 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE') and p.oid not in ('tw_identity.attachment_cleanup_target(uuid)'::regprocedure,'tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text)'::regprocedure)) then raise exception 'D2 cleanup allowlist invalid';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 file service private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 file service auth relation boundary failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled) then raise exception 'D2 file service changed disabled gates';end if;
end $guard$;
commit;
