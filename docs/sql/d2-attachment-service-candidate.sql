-- Disposable database candidate after D2.3. No login, credentials or live role membership.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled) then raise exception 'D2 service requires all five gates disabled'; end if;
 if exists(select 1 from pg_roles where rolname='tw_attachment_service') then raise exception 'D2 service role already exists'; end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='tw_identity' and p.proname in ('service_reserve_attachment','service_claim_attachment','my_attachment_status','require_committed_file_slots')) or (n.nspname='public' and p.proname='tw_d2_my_attachment_status')) then raise exception 'D2 service objects already exist'; end if;
end $guard$;
create role tw_attachment_service nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema tw_identity to tw_attachment_service;
-- The dedicated trusted backend, never a browser, supplies verified actor claims.
-- No direct table privileges and no grants to application roles.
create function tw_identity.service_reserve_attachment(p_submission uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;
begin
 r:=tw_identity.reserve_attachment(p_submission,p_revision,p_slot,p_key,p_bytes,p_mime,p_sha256);
 if not exists(select 1 from tw_identity.attachment_destinations where id=r.destination_id and mode='talaworks_managed') then raise exception 'Managed transfer unavailable' using errcode='42501';end if;
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 if exists(select 1 from tw_identity.attachment_transfer_attempts where reservation_id=r.id) then raise exception 'Read status before retrying' using errcode='40001';end if;
 return jsonb_build_object('reservationId',r.id,'submissionId',r.submission_id,'slotId',r.slot_id,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint,'bytes',r.expected_bytes,'mime',r.expected_mime);
end $$;
create function tw_identity.service_claim_attachment(p_submission uuid,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype;
begin
 r:=tw_identity.attachment_transfer_context(p_res,p_revision);
 if r.submission_id is distinct from p_submission or not exists(select 1 from tw_identity.attachment_destinations where id=r.destination_id and mode='talaworks_managed') then raise exception 'Access denied' using errcode='42501';end if;
 return tw_identity.claim_attachment_transfer(p_res,p_revision);
end $$;
create function tw_identity.my_attachment_status(p_submission uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; allowed boolean;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status<>'discarded';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 allowed:=coalesce(r.status='draft' and v.mode='talaworks_managed' and r.rule_version=(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id)
 and tw_identity.native_applicant_eligible(r.org_id,r.group_id)
 and exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots)
 and exists(select 1 from tw_identity.attachment_destinations d where d.id=v.destination_id and d.enabled and d.verified_at is not null and d.mode=v.mode),false);
 return jsonb_build_object('submissionId',r.id,'revision',r.revision,'ruleVersion',r.rule_version,'canUpload',allowed,'slots',coalesce(v.slots,'[]'::jsonb),
 'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',x.id,'slotId',x.slot_id,'bytes',x.expected_bytes,'mime',x.expected_mime,'expiresAt',floor(extract(epoch from x.expires_at)*1000)::bigint,
 'status',case when c.id is not null and t.state='committed' then 'committed' when t.state in ('claimed','stored') then 'unconfirmed' when x.expires_at<=now() then 'expired' else 'reserved' end,'attachmentId',c.id) order by x.created_at,x.id)
 from tw_identity.attachment_reservations x left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id left join tw_identity.committed_attachments c on c.reservation_id=x.id
 where x.submission_id=r.id and x.applicant_id=a),'[]'::jsonb));
end $$;
-- File-enabled submission readiness predicate for future atomic submit; not a submit route.
create function tw_identity.require_committed_file_slots(p_submission uuid) returns void
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; f jsonb; n bigint; total numeric; allocation bigint;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Transfers unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft';
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 -- Caller must also acquire these locks in the same transaction as future submit.
 perform 1 from tw_identity.organizations where id=r.org_id and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=r.org_id and id=r.group_id and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft' for update;
 if not found or not tw_identity.native_applicant_eligible(r.org_id,r.group_id) then raise exception 'Access denied' using errcode='42501';end if;
 if r.rule_version<>(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id) then raise exception 'Rules changed' using errcode='40001';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version;
 if not found or not exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots) then raise exception 'File rules unavailable' using errcode='42501';end if;
 select quota_bytes into allocation from tw_identity.attachment_destinations where id=v.destination_id and org_id=r.org_id and group_id=r.group_id and enabled and verified_at is not null and mode=v.mode for update;
 if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 select coalesce(sum(expected_bytes),0) into total from tw_identity.attachment_reservations where destination_id=v.destination_id;
 if total>allocation then raise exception 'Destination quota exceeded' using errcode='40001';end if;
 if exists(select 1 from tw_identity.attachment_reservations x left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id left join tw_identity.committed_attachments c on c.reservation_id=x.id
 where x.submission_id=r.id and (t.state is distinct from 'committed' or c.id is null or x.rule_version<>v.rule_version or x.destination_id<>v.destination_id or x.applicant_id<>a or not exists(select 1 from jsonb_array_elements(v.slots) slot where (slot->>'slotId')::uuid=x.slot_id and x.expected_bytes<=coalesce((slot->>'maxBytes')::bigint,9223372036854775807::bigint) and slot->'allowedMimeTypes' ? x.expected_mime))) then raise exception 'Unconfirmed attachments require reconciliation' using errcode='40001';end if;
 for f in select value from jsonb_array_elements(v.slots) loop
  select count(*) into n from tw_identity.attachment_reservations x join tw_identity.committed_attachments c on c.reservation_id=x.id join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id and t.state='committed'
  where x.submission_id=r.id and x.applicant_id=a and x.rule_version=v.rule_version and x.destination_id=v.destination_id and x.slot_id=(f->>'slotId')::uuid and x.expected_bytes<=coalesce((f->>'maxBytes')::bigint,9223372036854775807::bigint) and f->'allowedMimeTypes' ? x.expected_mime;
  if n<(f->>'minFiles')::bigint or n>coalesce((f->>'maxFiles')::bigint,9223372036854775807::bigint) then raise exception 'Attachment count not satisfied' using errcode='22023';end if;
 end loop;
end $$;
revoke all on function tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.my_attachment_status(uuid),tw_identity.require_committed_file_slots(uuid) from public,anon,authenticated;
grant execute on function tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.record_attachment_stored(uuid,uuid,uuid,text),tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text) to tw_attachment_service;
grant execute on function tw_identity.my_attachment_status(uuid) to authenticated;
create function public.tw_d2_my_attachment_status(p_submission uuid) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.my_attachment_status(p_submission)$$;
revoke all on function public.tw_d2_my_attachment_status(uuid) from public,anon,authenticated;
grant execute on function public.tw_d2_my_attachment_status(uuid) to authenticated;
-- Disallow a legacy discard while any attachment capacity remains charged.
create or replace function tw_identity.data_draft_command(p_id uuid,p_revision integer,p_command text,p_values jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.data_submissions%rowtype; v tw_identity.intake_rule_versions%rowtype; org uuid; grp uuid;
begin
 perform tw_identity.require_data_intake();
 if p_command is null or p_command not in ('save','submit','discard') or p_revision is null or p_revision<1 then raise exception 'Invalid command' using errcode='22023';end if;
 if p_command in ('submit','discard') and p_values is not null then raise exception 'Submit saved values only' using errcode='22023';end if;
 select org_id,group_id into org,grp from tw_identity.data_submissions where id=p_id and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=org for update;
 perform 1 from tw_identity.groups where org_id=org and id=grp for update;
 select * into r from tw_identity.data_submissions where id=p_id and applicant_id=a for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 -- Same draft, same submitted result after a lost response. No second receipt.
 if r.status='submitted' and p_command='submit' and p_revision=r.revision-1 then return tw_identity.data_submission_projection(r);end if;
 if r.status='discarded' and p_command='discard' and p_revision=r.revision-1 then return tw_identity.data_submission_projection(r);end if;
 if r.status<>'draft' or p_revision<>r.revision then raise exception 'Revision conflict' using errcode='40001';end if;
 -- A draft owner can discard obsolete or no-longer-eligible drafts; preserve the retry key.
 if p_command='discard' then
  if exists(select 1 from tw_identity.attachment_reservations where submission_id=r.id) then raise exception 'Attachments require verified cleanup before discard' using errcode='40001';end if;
  update tw_identity.data_submissions set status='discarded',metadata_values='{}'::jsonb,revision=revision+1,updated_at=now() where id=r.id returning * into r;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,org,'data_draft_discarded',r.id);
  return tw_identity.data_submission_projection(r);
 end if;
 v:=tw_identity.data_rule_for_applicant(org,grp);
 if r.rule_version<>v.version then raise exception 'Rules changed; draft cannot be submitted under old rules' using errcode='40001';end if;
 if p_command='save' then
  perform tw_identity.validate_data_values(v.metadata_fields,p_values,false);
  update tw_identity.data_submissions set metadata_values=p_values,revision=revision+1,updated_at=now() where id=r.id returning * into r;
 else
  perform tw_identity.validate_data_values(v.metadata_fields,r.metadata_values,true);
  perform tw_identity.data_repeat_check(org,grp,a,v.repeat_policy);
  update tw_identity.data_submissions set status='submitted',receipt_id=gen_random_uuid(),submitted_at=now(),updated_at=now(),revision=revision+1 where id=r.id returning * into r;
  insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,org,'data_submission_received',r.id);
 end if;
 return tw_identity.data_submission_projection(r);
end $$;


-- No activation or file-enabled create/save/submit function. No raw read or cleanup grants.
-- Preserve private service-only access, including on Supabase installations.
do $guard$
declare f record; r text; allowed boolean;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.service_claim_attachment(uuid,uuid,integer),tw_identity.my_attachment_status(uuid),tw_identity.require_committed_file_slots(uuid),tw_identity.data_draft_command(uuid,integer,text,jsonb),public.tw_d2_my_attachment_status(uuid) from service_role';
 end if;
 if not exists(select 1 from pg_roles where rolname='tw_attachment_service' and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls) then raise exception 'D2 service role attributes invalid';end if;
 if not has_schema_privilege('tw_attachment_service','tw_identity','USAGE') or has_schema_privilege('tw_attachment_service','tw_identity','CREATE') then raise exception 'D2 service schema privileges invalid';end if;
 foreach r in array array['anon','authenticated','service_role'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if pg_has_role(r,'tw_attachment_service','MEMBER') then raise exception 'D2 service role membership exposed';end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and has_table_privilege('tw_attachment_service',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 service direct table privileges exposed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 service function allowlist invalid';end if;
 for f in select p.oid,p.proname,n.nspname,p.prosecdef from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='tw_identity' and p.proname in ('service_reserve_attachment','service_claim_attachment','my_attachment_status','require_committed_file_slots','data_draft_command','attachment_transfer_context','claim_attachment_transfer','record_attachment_stored','commit_verified_attachment')) or (n.nspname='public' and p.proname='tw_d2_my_attachment_status') loop
  allowed:=f.proname in ('my_attachment_status','data_draft_command','tw_d2_my_attachment_status');
  if f.prosecdef<>(f.nspname='tw_identity') or has_function_privilege('anon',f.oid,'EXECUTE') or has_function_privilege('authenticated',f.oid,'EXECUTE')<>allowed then raise exception 'D2 application function boundary failed: %',f.proname;end if;
  if exists(select 1 from pg_roles where rolname='service_role') then
   if has_function_privilege('service_role',f.oid,'EXECUTE') then raise exception 'D2 service_role function boundary failed: %',f.proname;end if;
  end if;
 end loop;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled) then raise exception 'D2 service must preserve all disabled gates';end if;
end $guard$;
commit;
