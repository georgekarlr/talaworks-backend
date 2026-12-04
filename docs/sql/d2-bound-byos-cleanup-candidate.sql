-- D2.12 after mixed runtime. No login creation, gate activation or provider operation.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled) then raise exception 'D2 bound cleanup requires all nine gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 bound cleanup requires restricted roles and no operational login';end if;
 if not exists(select 1 from pg_class where oid='tw_identity.byos_destination_bindings'::regclass and relrowsecurity) or (select count(*) from pg_trigger where not tgisinternal and tgenabled='O' and ((tgname='byos_binding_immutable' and tgrelid='tw_identity.byos_destination_bindings'::regclass) or (tgname in ('byos_destination_scope_immutable','byos_registration_disabled') and tgrelid='tw_identity.attachment_destinations'::regclass)))<>3 then raise exception 'D2 bound cleanup registry guards missing';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('require_bound_byos_cleanup','bound_byos_cleanup_target','finish_bound_byos_cleanup','destination_accepts_new_files','configured_destination_accepts_new_files')) then raise exception 'D2 bound cleanup objects already exist';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column byos_cleanup_worker_enabled boolean not null default false;
-- Retire unbound cleanup access. Existing internal functions are called only by
-- checked wrappers. Managed cleanup needs a physical binding of its own first.
revoke execute on function tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) from tw_attachment_cleanup,tw_attachment_service,authenticated,anon,public;
create function tw_identity.require_bound_byos_cleanup(p_destination uuid,p_fingerprint text) returns void
language plpgsql security definer set search_path='' as $$
declare login_name text:=session_user;
begin
 if login_name<>'tw_attachment_cleanup_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_cleanup' then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit))
 or not pg_catalog.pg_has_role(login_name,'tw_attachment_cleanup','MEMBER')
 or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_cleanup') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER'))
 or not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_cleanup',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 -- Keep cleanup separately enabled after intake is disabled to avoid stranding existing capacity.
 perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled and byos_cleanup_worker_enabled for share;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if p_destination is null or p_fingerprint is null or p_fingerprint !~ '^[a-f0-9]{64}$' or not exists(
 select 1 from tw_identity.byos_destination_bindings b join tw_identity.attachment_destinations d on d.id=b.destination_id
 where b.destination_id=p_destination and b.provider='b2_native_v4' and b.fingerprint=p_fingerprint and d.mode='byos') then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
end $$;
create function tw_identity.bound_byos_cleanup_target(p_res uuid,p_destination uuid,p_fingerprint text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare target jsonb;
begin
 perform tw_identity.require_bound_byos_cleanup(p_destination,p_fingerprint);
 target:=tw_identity.attachment_cleanup_target(p_res);
 if (target->>'destinationId')::uuid is distinct from p_destination then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
 return target;
end $$;
create function tw_identity.finish_bound_byos_cleanup(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform tw_identity.require_bound_byos_cleanup(p_destination,p_fingerprint);
 if p_generation is null or not exists(select 1 from tw_identity.attachment_reservations where id=p_res and destination_id=p_destination and cleanup_requested_at is not null) then raise exception 'Cleanup binding mismatch' using errcode='42501';end if;
 -- The internal completion rechecks exact cleanup key, object ID, generation,
 -- pending draft and original lock order. Binding and destination scope are immutable.
 perform tw_identity.finish_attachment_cleanup(p_res,p_key,p_object,p_generation);
end $$;
revoke all on function tw_identity.require_bound_byos_cleanup(uuid,text),tw_identity.bound_byos_cleanup_target(uuid,uuid,text),tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
grant execute on function tw_identity.bound_byos_cleanup_target(uuid,uuid,text),tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text) to tw_attachment_cleanup;
-- No new files until the destination has a supported, separately gated cleanup path.
-- Managed transfers remain blocked until a managed physical binding exists.
-- Existing confirmed reads and pending cleanup are independent.
create function tw_identity.destination_accepts_new_files(p_destination uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select tw_identity.runtime_destination_registered(p_destination) and
 exists(select 1 from tw_identity.attachment_destinations d join tw_identity.byos_destination_bindings b on b.destination_id=d.id where d.id=p_destination and d.mode='byos' and b.provider='b2_native_v4')
 and exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled and byos_cleanup_worker_enabled and file_lifecycle_enabled)
$$;
create function tw_identity.configured_destination_accepts_new_files(p_destination uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select tw_identity.runtime_destination_configured(p_destination) and tw_identity.destination_accepts_new_files(p_destination)
$$;
create or replace function tw_identity.service_file_control(p_org uuid,p_group uuid,p_destinations uuid[]) returns jsonb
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
 where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version and tw_identity.configured_destination_accepts_new_files(d.id) and d.enabled and d.verified_at is not null and d.id=any(p_destinations)
 and d.quota_bytes>coalesce((select sum(y.expected_bytes) from tw_identity.attachment_reservations y where y.destination_id=d.id and y.released_at is null),0));
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,'status',g->>'status','publishedVersion',v.version,
 'repeatPolicy',v.repeat_policy,'intakeMode','files','canOpen',g->>'myRole'='Owner' and g->>'status'='paused' and ready,'canPause',false);
end $$;
create or replace function tw_identity.require_configured_file_rule(p_org uuid,p_group uuid,p_version integer,p_destinations uuid[]) returns void
language plpgsql stable security definer set search_path='' as $$
begin
 perform tw_identity.require_file_lifecycle();
 if not tw_identity.attachment_runtime_preflight(p_destinations) or not exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=p_version and tw_identity.configured_destination_accepts_new_files(x.destination_id) and x.destination_id=any(p_destinations)) then raise exception 'File runtime unavailable' using errcode='42501';end if;
end $$;
create or replace function tw_identity.file_rule_for_applicant(p_org uuid,p_group uuid) returns tw_identity.intake_rule_versions
language plpgsql stable security definer set search_path='' as $$
declare v tw_identity.intake_rule_versions%rowtype;
begin
 perform tw_identity.require_file_lifecycle();
 if not tw_identity.native_applicant_eligible(p_org,p_group) then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.intake_rule_versions where org_id=p_org and group_id=p_group order by version desc limit 1;
 if not found or not exists(select 1 from tw_identity.attachment_rule_versions x join tw_identity.group_attachment_plans p on p.org_id=x.org_id and p.group_id=x.group_id and p.mode=x.mode and p.destination_id=x.destination_id and p.slots=x.slots
 join tw_identity.attachment_destinations d on d.org_id=x.org_id and d.group_id=x.group_id and d.id=x.destination_id and d.mode=x.mode
 where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version and tw_identity.configured_destination_accepts_new_files(d.id) and d.enabled and d.verified_at is not null) then raise exception 'File rules unavailable' using errcode='42501';end if;
 return v;
end $$;
create or replace function tw_identity.service_reserve_attachment(p_submission uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;
begin
 perform tw_identity.require_file_lifecycle();
 r:=tw_identity.reserve_attachment(p_submission,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 if not tw_identity.configured_destination_accepts_new_files(r.destination_id) then raise exception 'Transfer cleanup path unavailable' using errcode='42501';end if;
 if exists(select 1 from tw_identity.attachment_transfer_attempts where reservation_id=r.id) then raise exception 'Read status before retrying' using errcode='40001';end if;
 return jsonb_build_object('reservationId',r.id,'submissionId',r.submission_id,'slotId',r.slot_id,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint,'bytes',r.expected_bytes,'mime',r.expected_mime);
end $$;
create or replace function tw_identity.service_claim_attachment(p_submission uuid,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;
begin
 perform tw_identity.require_file_lifecycle();
 r:=tw_identity.attachment_transfer_context(p_res,p_revision);
 if r.submission_id is distinct from p_submission or not tw_identity.configured_destination_accepts_new_files(r.destination_id) then raise exception 'Access denied' using errcode='42501';end if;
 return tw_identity.claim_attachment_transfer(p_res,p_revision);
end $$;
create or replace function tw_identity.attachment_transfer_context(p_res uuid,p_revision integer) returns tw_identity.attachment_reservations
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.attachment_reservations%rowtype; d tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; q bigint; used numeric;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 select * into r from tw_identity.attachment_reservations where id=p_res and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=r.org_id and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=r.org_id and id=r.group_id and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into d from tw_identity.data_submissions where id=r.submission_id and applicant_id=a and org_id=r.org_id and group_id=r.group_id and status='draft' for update;
 if not found or not tw_identity.native_applicant_eligible(r.org_id,r.group_id) then raise exception 'Access denied' using errcode='42501';end if;
 if p_revision is null or d.revision<>p_revision or d.rule_version<>r.rule_version or r.rule_version<>(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id) then raise exception 'Revision conflict' using errcode='40001';end if;
 select * into strict r from tw_identity.attachment_reservations where id=p_res and applicant_id=a for update;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version and destination_id=r.destination_id;
 if not found or not exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots) then raise exception 'File rules unavailable' using errcode='42501';end if;
 select quota_bytes into q from tw_identity.attachment_destinations where id=r.destination_id and org_id=r.org_id and group_id=r.group_id and mode=v.mode and enabled and verified_at is not null for update;
 if not found or not tw_identity.configured_destination_accepts_new_files(r.destination_id) then raise exception 'Destination unavailable' using errcode='42501';end if;
 select coalesce(sum(expected_bytes),0) into used from tw_identity.attachment_reservations where destination_id=r.destination_id and released_at is null;
 if r.released_at is not null or r.cleanup_requested_at is not null or used>q or r.expires_at<=clock_timestamp() then raise exception 'Reservation unavailable' using errcode='40001';end if;
 return r;
end $$;
create or replace function tw_identity.my_attachment_status(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; allowed boolean;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status<>'discarded';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 allowed:=coalesce(r.status='draft' and tw_identity.destination_accepts_new_files(v.destination_id) and r.rule_version=(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id)
 and tw_identity.native_applicant_eligible(r.org_id,r.group_id)
 and exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots)
 and exists(select 1 from tw_identity.attachment_destinations d where d.id=v.destination_id and d.enabled and d.verified_at is not null and d.mode=v.mode),false);
 return jsonb_build_object('submissionId',r.id,'revision',r.revision,'ruleVersion',r.rule_version,'canUpload',allowed,'cleanupAvailable',r.status='draft' and exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled),'slots',coalesce(v.slots,'[]'::jsonb),
 'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',x.id,'slotId',x.slot_id,'bytes',x.expected_bytes,'mime',x.expected_mime,'expiresAt',floor(extract(epoch from x.expires_at)*1000)::bigint,
 'status',case when x.cleanup_requested_at is not null then 'removal_pending' when c.id is not null and t.state='committed' then 'committed' when t.state in ('claimed','stored') then 'unconfirmed' when x.expires_at<=now() then 'expired' else 'reserved' end,'attachmentId',case when x.cleanup_requested_at is null then c.id else null end,'canRemove',r.status='draft' and exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled) and x.cleanup_requested_at is null and (t.reservation_id is null or t.state='committed' or (t.state='stored' and x.expires_at<=now()))) order by x.created_at,x.id)
 from tw_identity.attachment_reservations x left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id left join tw_identity.committed_attachments c on c.reservation_id=x.id
 where x.submission_id=r.id and x.applicant_id=a and x.released_at is null),'[]'::jsonb));
end $$;

revoke all on function tw_identity.destination_accepts_new_files(uuid),tw_identity.configured_destination_accepts_new_files(uuid) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- No direct access to the internal cleanup commands or new predicates.
revoke all on function tw_identity.require_bound_byos_cleanup(uuid,text),tw_identity.bound_byos_cleanup_target(uuid,uuid,text),tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text),tw_identity.destination_accepts_new_files(uuid),tw_identity.configured_destination_accepts_new_files(uuid),tw_identity.service_file_control(uuid,uuid,uuid[]),tw_identity.require_configured_file_rule(uuid,uuid,integer,uuid[]),tw_identity.file_rule_for_applicant(uuid,uuid),tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.attachment_transfer_context(uuid,integer),tw_identity.my_attachment_status(uuid),tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) from public,anon;
do $guard$
declare r text; f record; auth_allowed boolean; service_allowed boolean; cleanup_allowed boolean;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.require_bound_byos_cleanup(uuid,text),tw_identity.bound_byos_cleanup_target(uuid,uuid,text),tw_identity.finish_bound_byos_cleanup(uuid,uuid,uuid,text,uuid,text),tw_identity.destination_accepts_new_files(uuid),tw_identity.configured_destination_accepts_new_files(uuid),tw_identity.service_file_control(uuid,uuid,uuid[]),tw_identity.require_configured_file_rule(uuid,uuid,integer,uuid[]),tw_identity.file_rule_for_applicant(uuid,uuid),tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.attachment_transfer_context(uuid,integer),tw_identity.my_attachment_status(uuid),tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_bound_byos_cleanup','bound_byos_cleanup_target','finish_bound_byos_cleanup','destination_accepts_new_files','configured_destination_accepts_new_files','service_file_control','require_configured_file_rule','file_rule_for_applicant','service_reserve_attachment','service_claim_attachment','attachment_transfer_context','my_attachment_status','attachment_cleanup_target','finish_attachment_cleanup'))<>14 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('require_bound_byos_cleanup','bound_byos_cleanup_target','finish_bound_byos_cleanup','destination_accepts_new_files','configured_destination_accepts_new_files')) then raise exception 'D2 bound cleanup function inventory invalid';end if;
 for f in select p.oid,p.proname,p.prosecdef from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('require_bound_byos_cleanup','bound_byos_cleanup_target','finish_bound_byos_cleanup','destination_accepts_new_files','configured_destination_accepts_new_files','service_file_control','require_configured_file_rule','file_rule_for_applicant','service_reserve_attachment','service_claim_attachment','attachment_transfer_context','my_attachment_status','attachment_cleanup_target','finish_attachment_cleanup') loop
  auth_allowed:=f.proname='my_attachment_status';
  service_allowed:=f.proname in ('service_file_control','service_reserve_attachment','service_claim_attachment');
  cleanup_allowed:=f.proname in ('bound_byos_cleanup_target','finish_bound_byos_cleanup');
  if not f.prosecdef or has_function_privilege('anon',f.oid,'EXECUTE') or has_function_privilege('authenticated',f.oid,'EXECUTE')<>auth_allowed or has_function_privilege('tw_attachment_service',f.oid,'EXECUTE')<>service_allowed or has_function_privilege('tw_attachment_cleanup',f.oid,'EXECUTE')<>cleanup_allowed then raise exception 'D2 bound cleanup function boundary failed: %',f.proname;end if;
  if exists(select 1 from pg_roles where rolname='service_role') then
   if has_function_privilege('service_role',f.oid,'EXECUTE') then raise exception 'D2 bound cleanup service_role boundary failed: %',f.proname;end if;
  end if;
 end loop;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE')) is distinct from array['attachment_bind_runtime','attachment_runtime_preflight','commit_verified_attachment','record_attachment_stored','service_attachment_read_target','service_claim_attachment','service_file_command','service_file_control','service_file_create','service_file_form','service_open_file_intake','service_reserve_attachment'] then raise exception 'D2 bound cleanup service allowlist invalid';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE')) is distinct from array['bound_byos_cleanup_target','finish_bound_byos_cleanup'] then raise exception 'D2 bound cleanup worker allowlist invalid';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 bound cleanup private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 bound cleanup auth relation boundary failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled) then raise exception 'D2 bound cleanup requires all ten gates disabled';end if;
 if tw_identity.destination_accepts_new_files(null::uuid) is distinct from false or tw_identity.configured_destination_accepts_new_files(null::uuid) is distinct from false then raise exception 'D2 bound cleanup must deny unconfigured destinations';end if;
 begin
  perform tw_identity.require_bound_byos_cleanup(null::uuid,null::text);
  raise exception 'D2 bound cleanup must deny unconfigured worker';
 exception when insufficient_privilege then null;
 end;
end $guard$;
commit;
