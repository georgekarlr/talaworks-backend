-- After D2.10. Disabled byos gate unchanged. Private trusted service manifest.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled) then raise exception 'D2 mixed runtime requires all nine gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname='tw_attachment_api_login') then raise exception 'D2 mixed runtime requires restricted roles and no operational login';end if;
 if not exists(select 1 from pg_class where oid='tw_identity.byos_destination_bindings'::regclass and relrowsecurity) then raise exception 'D2 mixed runtime requires private BYOS registry';end if;
 if (select count(*) from pg_trigger where not tgisinternal and tgenabled='O' and ((tgname='byos_binding_immutable' and tgrelid='tw_identity.byos_destination_bindings'::regclass) or (tgname in ('byos_destination_scope_immutable','byos_registration_disabled') and tgrelid='tw_identity.attachment_destinations'::regclass)))<>3 then raise exception 'D2 mixed runtime requires BYOS registry guards';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('runtime_destination_registered','runtime_destination_configured','attachment_bind_runtime')) then raise exception 'D2 mixed runtime objects already exist';end if;
end $guard$;
-- For application status/list only: never exposes a fingerprint or provider coordinates.
create function tw_identity.runtime_destination_registered(p_id uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from tw_identity.attachment_destinations d where d.id=p_id and d.enabled and d.verified_at is not null and
 (d.mode='talaworks_managed' or (d.mode='byos' and exists(select 1 from tw_identity.data_intake_gate where singleton and byos_enabled)
 and exists(select 1 from tw_identity.byos_destination_bindings b where b.destination_id=d.id and b.provider='b2_native_v4'))))
$$;
-- Only service transactions set the manifest. App roles cannot invoke trusted functions.
-- Match current registry on every read; no fallback to another configured store.
create function tw_identity.runtime_destination_configured(p_id uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select tw_identity.runtime_destination_registered(p_id) and exists(
 select 1 from jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m
 join tw_identity.attachment_destinations d on d.id=p_id and m->>'destinationId'=d.id::text and m->>'mode'=d.mode
 left join tw_identity.byos_destination_bindings b on b.destination_id=d.id
 where (d.mode='talaworks_managed' and m->'fingerprint'='null'::jsonb)
 or (d.mode='byos' and m->>'fingerprint'=b.fingerprint and b.provider='b2_native_v4'))
$$;
create or replace function tw_identity.attachment_runtime_preflight(p_destinations uuid[]) returns boolean
language plpgsql stable security definer set search_path='' as $$
declare login_name text:=session_user; ok boolean;
begin
 if login_name<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then return false;end if;
 if p_destinations is null or cardinality(p_destinations) not between 1 and 32 or array_position(p_destinations,null) is not null or cardinality(p_destinations)<>(select count(distinct x) from unnest(p_destinations) x) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname=login_name and rolcanlogin and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls or rolinherit)) then return false;end if;
 if not pg_catalog.pg_has_role(login_name,'tw_attachment_service','MEMBER') or exists(select 1 from pg_catalog.pg_roles r where r.rolname not in (login_name,'tw_attachment_service') and pg_catalog.pg_has_role(login_name,r.oid,'MEMBER')) then return false;end if;
 if not exists(select 1 from pg_catalog.pg_stat_ssl where pid=pg_backend_pid() and ssl) then return false;end if;
 if exists(select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace where n.nspname in ('tw_identity','auth') and c.relkind in ('r','p','v','m','f') and
 (pg_catalog.has_table_privilege(login_name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or pg_catalog.has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then return false;end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and enabled and processing_enabled and attachment_planning_enabled and attachment_reservations_enabled and attachment_transfers_enabled and attachment_cleanup_enabled) then return false;end if;
 select count(*)=cardinality(p_destinations) into ok from tw_identity.attachment_destinations where id=any(p_destinations) and tw_identity.runtime_destination_configured(id);
 return coalesce(ok,false);
end $$;

create function tw_identity.attachment_bind_runtime(p_manifest jsonb) returns boolean
language plpgsql security definer set search_path='' as $$
declare ids uuid[]; item jsonb;
begin
 perform set_config('tw.runtime_destinations','[]',true);
 if session_user<>'tw_attachment_api_login' or coalesce(current_setting('role',true),'')<>'tw_attachment_service' then return false;end if;
 if p_manifest is null or jsonb_typeof(p_manifest)<>'array' then return false;end if;
 if jsonb_array_length(p_manifest) not between 1 and 32 then return false;end if;
 for item in select value from jsonb_array_elements(p_manifest) loop
  if jsonb_typeof(item)<>'object' then return false;end if;
  if (select array_agg(k order by k) from jsonb_object_keys(item) k) is distinct from array['destinationId','fingerprint','mode'] or
   jsonb_typeof(item->'destinationId') is distinct from 'string' or (item->>'destinationId') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
   (item->>'mode' not in ('talaworks_managed','byos')) is not false or
   (item->>'mode'='talaworks_managed' and item->'fingerprint' is distinct from 'null'::jsonb) or
   (item->>'mode'='byos' and (jsonb_typeof(item->'fingerprint') is distinct from 'string' or (item->>'fingerprint') !~ '^[a-f0-9]{64}$')) then return false;end if;
 end loop;
 select array_agg((m->>'destinationId')::uuid) into ids from jsonb_array_elements(p_manifest) m;
 if cardinality(ids)<>(select count(distinct x) from unnest(ids) x) then return false;end if;
 perform set_config('tw.runtime_destinations',p_manifest::text,true);
 if not tw_identity.attachment_runtime_preflight(ids) then
  perform set_config('tw.runtime_destinations','[]',true);
  return false;
 end if;
 return true;
end $$;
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
 where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version and tw_identity.runtime_destination_configured(d.id) and d.enabled and d.verified_at is not null and d.id=any(p_destinations)
 and d.quota_bytes>coalesce((select sum(y.expected_bytes) from tw_identity.attachment_reservations y where y.destination_id=d.id and y.released_at is null),0));
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,'status',g->>'status','publishedVersion',v.version,
 'repeatPolicy',v.repeat_policy,'intakeMode','files','canOpen',g->>'myRole'='Owner' and g->>'status'='paused' and ready,'canPause',false);
end $$;
create or replace function tw_identity.require_configured_file_rule(p_org uuid,p_group uuid,p_version integer,p_destinations uuid[]) returns void
language plpgsql stable security definer set search_path='' as $$
begin
 perform tw_identity.require_file_lifecycle();
 if not tw_identity.attachment_runtime_preflight(p_destinations) or not exists(select 1 from tw_identity.attachment_rule_versions x where x.org_id=p_org and x.group_id=p_group and x.rule_version=p_version and tw_identity.runtime_destination_configured(x.destination_id) and x.destination_id=any(p_destinations)) then raise exception 'File runtime unavailable' using errcode='42501';end if;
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
 where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version and tw_identity.runtime_destination_configured(d.id) and d.enabled and d.verified_at is not null) then raise exception 'File rules unavailable' using errcode='42501';end if;
 return v;
end $$;
create or replace function tw_identity.service_reserve_attachment(p_submission uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;
begin
 perform tw_identity.require_file_lifecycle();
 r:=tw_identity.reserve_attachment(p_submission,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 if not tw_identity.runtime_destination_configured(r.destination_id) then raise exception 'Managed transfer unavailable' using errcode='42501';end if;
 if exists(select 1 from tw_identity.attachment_transfer_attempts where reservation_id=r.id) then raise exception 'Read status before retrying' using errcode='40001';end if;
 return jsonb_build_object('reservationId',r.id,'submissionId',r.submission_id,'slotId',r.slot_id,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint,'bytes',r.expected_bytes,'mime',r.expected_mime);
end $$;
create or replace function tw_identity.service_claim_attachment(p_submission uuid,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;
begin
 perform tw_identity.require_file_lifecycle();
 r:=tw_identity.attachment_transfer_context(p_res,p_revision);
 if r.submission_id is distinct from p_submission or not tw_identity.runtime_destination_configured(r.destination_id) then raise exception 'Access denied' using errcode='42501';end if;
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
 if not found or not tw_identity.runtime_destination_configured(r.destination_id) then raise exception 'Destination unavailable' using errcode='42501';end if;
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
 allowed:=coalesce(r.status='draft' and tw_identity.runtime_destination_registered(v.destination_id) and r.rule_version=(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id)
 and tw_identity.native_applicant_eligible(r.org_id,r.group_id)
 and exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots)
 and exists(select 1 from tw_identity.attachment_destinations d where d.id=v.destination_id and d.enabled and d.verified_at is not null and d.mode=v.mode),false);
 return jsonb_build_object('submissionId',r.id,'revision',r.revision,'ruleVersion',r.rule_version,'canUpload',allowed,'cleanupAvailable',r.status='draft' and exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled),'slots',coalesce(v.slots,'[]'::jsonb),
 'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',x.id,'slotId',x.slot_id,'bytes',x.expected_bytes,'mime',x.expected_mime,'expiresAt',floor(extract(epoch from x.expires_at)*1000)::bigint,
 'status',case when x.cleanup_requested_at is not null then 'removal_pending' when c.id is not null and t.state='committed' then 'committed' when t.state in ('claimed','stored') then 'unconfirmed' when x.expires_at<=now() then 'expired' else 'reserved' end,'attachmentId',case when x.cleanup_requested_at is null then c.id else null end,'canRemove',r.status='draft' and exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled) and x.cleanup_requested_at is null and (t.reservation_id is null or t.state='committed' or (t.state='stored' and x.expires_at<=now()))) order by x.created_at,x.id)
 from tw_identity.attachment_reservations x left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id left join tw_identity.committed_attachments c on c.reservation_id=x.id
 where x.submission_id=r.id and x.applicant_id=a and x.released_at is null),'[]'::jsonb));
end $$;
create or replace function tw_identity.submitted_attachment_list(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare r tw_identity.data_submissions%rowtype;
begin
 r:=tw_identity.attachment_read_scope(p_submission);
 return jsonb_build_object('submissionId',r.id,'items',coalesce((select jsonb_agg(jsonb_build_object('attachmentId',c.id,'slotId',x.slot_id,'label',f.value->>'label','bytes',x.expected_bytes,'mime',x.expected_mime) order by x.created_at,x.id)
 from tw_identity.attachment_reservations x join tw_identity.committed_attachments c on c.reservation_id=x.id
 join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id and t.state='committed'
 join tw_identity.attachment_rule_versions v on v.org_id=x.org_id and v.group_id=x.group_id and v.rule_version=x.rule_version and v.destination_id=x.destination_id
 join tw_identity.attachment_destinations d on d.id=x.destination_id and d.mode=v.mode and tw_identity.runtime_destination_registered(d.id) and d.enabled and d.verified_at is not null
 cross join lateral jsonb_array_elements(v.slots) f(value)
 where x.submission_id=r.id and x.org_id=r.org_id and x.group_id=r.group_id and x.applicant_id=r.applicant_id and x.rule_version=r.rule_version and x.released_at is null and x.cleanup_requested_at is null and (f.value->>'slotId')::uuid=x.slot_id),'[]'::jsonb));
end $$;
create or replace function tw_identity.service_attachment_read_target(p_submission uuid,p_attachment uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare r tw_identity.data_submissions%rowtype; result jsonb;
begin
 r:=tw_identity.attachment_read_scope(p_submission);
 select jsonb_build_object('submissionId',r.id,'attachmentId',c.id,'destinationId',x.destination_id,'objectId',x.object_id,'generation',t.generation,'bytes',x.expected_bytes,'sha256',x.expected_sha256,'mime',x.expected_mime) into result
 from tw_identity.attachment_reservations x join tw_identity.committed_attachments c on c.reservation_id=x.id
 join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id and t.state='committed'
 join tw_identity.attachment_rule_versions v on v.org_id=x.org_id and v.group_id=x.group_id and v.rule_version=x.rule_version and v.destination_id=x.destination_id
 join tw_identity.attachment_destinations d on d.id=x.destination_id and d.mode=v.mode and tw_identity.runtime_destination_configured(d.id) and d.enabled and d.verified_at is not null
 where c.id=p_attachment and x.submission_id=r.id and x.org_id=r.org_id and x.group_id=r.group_id and x.applicant_id=r.applicant_id and x.rule_version=r.rule_version and x.released_at is null and x.cleanup_requested_at is null;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 return result;
end $$;

revoke all on function tw_identity.runtime_destination_registered(uuid),tw_identity.runtime_destination_configured(uuid),tw_identity.attachment_bind_runtime(jsonb) from public,anon,authenticated,tw_attachment_cleanup,tw_attachment_service;
grant execute on function tw_identity.attachment_bind_runtime(jsonb) to tw_attachment_service;
-- Existing security-definer entry points call private predicates; no direct registry grants.
-- Stored-marker reconciliation does not require an active manifest, so known writes can be recorded.
-- Cleanup remains separate. No gate changes or worker provisioning.
-- Preserve applicant status/list grants and narrowly expand the service allowlist.
revoke all on function tw_identity.runtime_destination_registered(uuid),tw_identity.runtime_destination_configured(uuid),tw_identity.attachment_bind_runtime(jsonb),tw_identity.attachment_runtime_preflight(uuid[]),tw_identity.service_file_control(uuid,uuid,uuid[]),tw_identity.require_configured_file_rule(uuid,uuid,integer,uuid[]),tw_identity.file_rule_for_applicant(uuid,uuid),tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.attachment_transfer_context(uuid,integer),tw_identity.my_attachment_status(uuid),tw_identity.submitted_attachment_list(uuid),tw_identity.service_attachment_read_target(uuid,uuid) from public,anon,tw_attachment_cleanup;
do $guard$
declare r text; f record; auth_allowed boolean; service_allowed boolean;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.runtime_destination_registered(uuid),tw_identity.runtime_destination_configured(uuid),tw_identity.attachment_bind_runtime(jsonb),tw_identity.attachment_runtime_preflight(uuid[]),tw_identity.service_file_control(uuid,uuid,uuid[]),tw_identity.require_configured_file_rule(uuid,uuid,integer,uuid[]),tw_identity.file_rule_for_applicant(uuid,uuid),tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.attachment_transfer_context(uuid,integer),tw_identity.my_attachment_status(uuid),tw_identity.submitted_attachment_list(uuid),tw_identity.service_attachment_read_target(uuid,uuid) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('runtime_destination_registered','runtime_destination_configured','attachment_bind_runtime','attachment_runtime_preflight','service_file_control','require_configured_file_rule','file_rule_for_applicant','service_reserve_attachment','service_claim_attachment','attachment_transfer_context','my_attachment_status','submitted_attachment_list','service_attachment_read_target'))<>13 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('runtime_destination_registered','runtime_destination_configured','attachment_bind_runtime')) then raise exception 'D2 mixed runtime function inventory invalid';end if;
 for f in select p.oid,p.proname,p.prosecdef from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('runtime_destination_registered','runtime_destination_configured','attachment_bind_runtime','attachment_runtime_preflight','service_file_control','require_configured_file_rule','file_rule_for_applicant','service_reserve_attachment','service_claim_attachment','attachment_transfer_context','my_attachment_status','submitted_attachment_list','service_attachment_read_target') loop
  auth_allowed:=f.proname in ('my_attachment_status','submitted_attachment_list');
  service_allowed:=f.proname in ('attachment_bind_runtime','attachment_runtime_preflight','service_file_control','service_reserve_attachment','service_claim_attachment','service_attachment_read_target');
  if not f.prosecdef or has_function_privilege('anon',f.oid,'EXECUTE') or has_function_privilege('authenticated',f.oid,'EXECUTE')<>auth_allowed or has_function_privilege('tw_attachment_service',f.oid,'EXECUTE')<>service_allowed or has_function_privilege('tw_attachment_cleanup',f.oid,'EXECUTE') then raise exception 'D2 mixed runtime function boundary failed: %',f.proname;end if;
  if exists(select 1 from pg_roles where rolname='service_role') then
   if has_function_privilege('service_role',f.oid,'EXECUTE') then raise exception 'D2 mixed runtime service_role boundary failed: %',f.proname;end if;
  end if;
 end loop;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE')) is distinct from array['attachment_bind_runtime','attachment_runtime_preflight','commit_verified_attachment','record_attachment_stored','service_attachment_read_target','service_claim_attachment','service_file_command','service_file_control','service_file_create','service_file_form','service_open_file_intake','service_reserve_attachment'] then raise exception 'D2 mixed runtime service allowlist invalid';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE')) is distinct from array['attachment_cleanup_target','finish_attachment_cleanup'] then raise exception 'D2 mixed runtime cleanup allowlist invalid';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 mixed runtime private relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 mixed runtime auth relation boundary failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled) then raise exception 'D2 mixed runtime changed disabled gates';end if;
 if tw_identity.attachment_runtime_preflight(array[]::uuid[]) is distinct from false or tw_identity.attachment_bind_runtime('[]'::jsonb) is distinct from false or tw_identity.runtime_destination_registered(null::uuid) is distinct from false or tw_identity.runtime_destination_configured(null::uuid) is distinct from false then raise exception 'D2 mixed runtime must deny unconfigured access';end if;
end $guard$;
commit;
