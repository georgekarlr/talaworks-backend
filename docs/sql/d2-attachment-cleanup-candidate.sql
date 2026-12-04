-- Candidate only after D2.4. No actual provider deletion or worker credentials.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled) then raise exception 'D2 cleanup requires all five existing gates disabled';end if;
 if not exists(select 1 from pg_roles where rolname='tw_attachment_service' and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls) then raise exception 'D2 cleanup requires restricted D2.4 role';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='tw_identity' and p.proname in ('request_attachment_removal','attachment_cleanup_target','finish_attachment_cleanup')) or (n.nspname='public' and p.proname='tw_d2_request_attachment_removal')) then raise exception 'D2 cleanup objects already exist';end if;
end $guard$;
alter table tw_identity.data_intake_gate add column attachment_cleanup_enabled boolean not null default false;
alter table tw_identity.attachment_reservations
 add column cleanup_requested_at timestamptz,
 add column cleanup_key uuid unique,
 add column released_at timestamptz,
 add column release_reason text check(release_reason in ('never_claimed','verified_absent')),
 add constraint attachment_cleanup_state check(
  (cleanup_requested_at is null)=(cleanup_key is null) and
  (released_at is null)=(release_reason is null) and
  (release_reason is distinct from 'verified_absent' or cleanup_key is not null));
create index attachment_live_capacity on tw_identity.attachment_reservations(destination_id) where released_at is null;

create or replace function tw_identity.reserve_attachment(p_submission uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns tw_identity.attachment_reservations
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); org uuid; grp uuid; draft tw_identity.data_submissions%rowtype; v tw_identity.attachment_rule_versions%rowtype; dst tw_identity.attachment_destinations%rowtype; prior tw_identity.attachment_reservations%rowtype; slot jsonb; used numeric; n bigint;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_reservations_enabled) then raise exception 'Reservations unavailable' using errcode='42501';end if;
 if p_submission is null or p_slot is null or p_key is null or p_bytes is null or p_bytes not between 1 and 10485760 or p_mime is null or p_mime not in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain') or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$' then raise exception 'Invalid reservation' using errcode='22023';end if;
 select org_id,group_id into org,grp from tw_identity.data_submissions where id=p_submission and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=org and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.groups where org_id=org and id=grp and status='active' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 select * into draft from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft' for update;
 if not found or not tw_identity.native_applicant_eligible(org,grp) then raise exception 'Access denied' using errcode='42501';end if;
 if p_revision is null or p_revision<>draft.revision then raise exception 'Revision conflict' using errcode='40001';end if;
 if draft.rule_version<>(select max(version) from tw_identity.intake_rule_versions where org_id=org and group_id=grp) then raise exception 'Rules changed' using errcode='40001';end if;
 select * into v from tw_identity.attachment_rule_versions where org_id=org and group_id=grp and rule_version=draft.rule_version;
 if not found or not exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=org and p.group_id=grp and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots) then raise exception 'File rules unavailable' using errcode='42501';end if;
 select f into slot from jsonb_array_elements(v.slots) f where (f->>'slotId')::uuid=p_slot;
 if not found or p_bytes>coalesce((slot->>'maxBytes')::bigint,9223372036854775807::bigint) or not (slot->'allowedMimeTypes' ? p_mime) then raise exception 'Slot constraints' using errcode='22023';end if;
 select * into dst from tw_identity.attachment_destinations where org_id=org and group_id=grp and id=v.destination_id and mode=v.mode and enabled and verified_at is not null for update;
 if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
 select * into prior from tw_identity.attachment_reservations where submission_id=p_submission and request_key=p_key;
 if found then
  if prior.released_at is not null or prior.cleanup_requested_at is not null or prior.slot_id<>p_slot or prior.expected_bytes<>p_bytes or prior.expected_mime<>p_mime or prior.expected_sha256<>p_sha256 or prior.expires_at<=clock_timestamp() then raise exception 'Reservation key conflict or expired' using errcode='40001';end if;
  return prior;
 end if;
 select count(*) into n from tw_identity.attachment_reservations where submission_id=p_submission and slot_id=p_slot and released_at is null;
 if n>=coalesce((slot->>'maxFiles')::bigint,9223372036854775807::bigint) then raise exception 'Slot capacity exceeded' using errcode='40001';end if;
 select coalesce(sum(expected_bytes),0) into used from tw_identity.attachment_reservations where destination_id=dst.id and released_at is null;
 if used+p_bytes>dst.quota_bytes then raise exception 'Storage capacity exceeded' using errcode='40001';end if;
 insert into tw_identity.attachment_reservations(org_id,group_id,rule_version,destination_id,submission_id,applicant_id,slot_id,request_key,expected_bytes,expected_sha256,expected_mime,expires_at)
 values(org,grp,v.rule_version,dst.id,p_submission,a,p_slot,p_key,p_bytes,p_sha256,p_mime,clock_timestamp()+interval '5 minutes') returning * into prior;
 return prior;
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
 if not found then raise exception 'Destination unavailable' using errcode='42501';end if;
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
 allowed:=coalesce(r.status='draft' and v.mode='talaworks_managed' and r.rule_version=(select max(version) from tw_identity.intake_rule_versions where org_id=r.org_id and group_id=r.group_id)
 and tw_identity.native_applicant_eligible(r.org_id,r.group_id)
 and exists(select 1 from tw_identity.group_attachment_plans p where p.org_id=r.org_id and p.group_id=r.group_id and p.mode=v.mode and p.destination_id=v.destination_id and p.slots=v.slots)
 and exists(select 1 from tw_identity.attachment_destinations d where d.id=v.destination_id and d.enabled and d.verified_at is not null and d.mode=v.mode),false);
 return jsonb_build_object('submissionId',r.id,'revision',r.revision,'ruleVersion',r.rule_version,'canUpload',allowed,'cleanupAvailable',r.status='draft' and exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled),'slots',coalesce(v.slots,'[]'::jsonb),
 'items',coalesce((select jsonb_agg(jsonb_build_object('reservationId',x.id,'slotId',x.slot_id,'bytes',x.expected_bytes,'mime',x.expected_mime,'expiresAt',floor(extract(epoch from x.expires_at)*1000)::bigint,
 'status',case when x.cleanup_requested_at is not null then 'removal_pending' when c.id is not null and t.state='committed' then 'committed' when t.state in ('claimed','stored') then 'unconfirmed' when x.expires_at<=now() then 'expired' else 'reserved' end,'attachmentId',case when x.cleanup_requested_at is null then c.id else null end,'canRemove',r.status='draft' and exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled) and x.cleanup_requested_at is null and (t.reservation_id is null or t.state='committed' or (t.state='stored' and x.expires_at<=now()))) order by x.created_at,x.id)
 from tw_identity.attachment_reservations x left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id left join tw_identity.committed_attachments c on c.reservation_id=x.id
 where x.submission_id=r.id and x.applicant_id=a and x.released_at is null),'[]'::jsonb));
end $$;

create or replace function tw_identity.require_committed_file_slots(p_submission uuid) returns void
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
 select coalesce(sum(expected_bytes),0) into total from tw_identity.attachment_reservations where destination_id=v.destination_id and released_at is null;
 if total>allocation then raise exception 'Destination quota exceeded' using errcode='40001';end if;
 if exists(select 1 from tw_identity.attachment_reservations x left join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id left join tw_identity.committed_attachments c on c.reservation_id=x.id
 where x.submission_id=r.id and x.released_at is null and (x.cleanup_requested_at is not null or t.state is distinct from 'committed' or c.id is null or x.rule_version<>v.rule_version or x.destination_id<>v.destination_id or x.applicant_id<>a or not exists(select 1 from jsonb_array_elements(v.slots) slot where (slot->>'slotId')::uuid=x.slot_id and x.expected_bytes<=coalesce((slot->>'maxBytes')::bigint,9223372036854775807::bigint) and slot->'allowedMimeTypes' ? x.expected_mime))) then raise exception 'Unconfirmed attachments require reconciliation' using errcode='40001';end if;
 for f in select value from jsonb_array_elements(v.slots) loop
  select count(*) into n from tw_identity.attachment_reservations x join tw_identity.committed_attachments c on c.reservation_id=x.id join tw_identity.attachment_transfer_attempts t on t.reservation_id=x.id and t.state='committed'
  where x.submission_id=r.id and x.released_at is null and x.cleanup_requested_at is null and x.applicant_id=a and x.rule_version=v.rule_version and x.destination_id=v.destination_id and x.slot_id=(f->>'slotId')::uuid and x.expected_bytes<=coalesce((f->>'maxBytes')::bigint,9223372036854775807::bigint) and f->'allowedMimeTypes' ? x.expected_mime;
  if n<(f->>'minFiles')::bigint or n>coalesce((f->>'maxFiles')::bigint,9223372036854775807::bigint) then raise exception 'Attachment count not satisfied' using errcode='22023';end if;
 end loop;
end $$;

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
  if exists(select 1 from tw_identity.attachment_reservations where submission_id=r.id and released_at is null) then raise exception 'Attachments require verified cleanup before discard' using errcode='40001';end if;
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



-- All changes serialize with claim/commit under the same org/group/draft/destination locks.
-- Cancel before any claim, or request removal only for a known completed provider write.
-- An unknown write (claimed with no generation) is NEVER released here.
create function tw_identity.request_attachment_removal(p_submission uuid,p_res uuid,p_revision integer,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor(); r tw_identity.attachment_reservations%rowtype; d tw_identity.data_submissions%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
begin
 perform tw_identity.require_attachment_planning();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 if p_confirm is distinct from true or p_revision is null then raise exception 'Confirmation required' using errcode='22023';end if;
 select * into r from tw_identity.attachment_reservations where id=p_res and submission_id=p_submission and applicant_id=a;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=r.org_id for update;
 perform 1 from tw_identity.groups where org_id=r.org_id and id=r.group_id for update;
 select * into d from tw_identity.data_submissions where id=p_submission and applicant_id=a and status='draft' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=r.destination_id for update;
 select * into strict r from tw_identity.attachment_reservations where id=p_res for update;
 if d.revision<>p_revision then raise exception 'Revision conflict' using errcode='40001';end if;
 if r.released_at is not null or r.cleanup_requested_at is not null then return tw_identity.my_attachment_status(p_submission);end if;
 select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
 if not found then
  update tw_identity.attachment_reservations set released_at=clock_timestamp(),release_reason='never_claimed' where id=r.id;
 elsif t.state='committed' or (t.state='stored' and r.expires_at<=clock_timestamp()) then
  update tw_identity.attachment_reservations set cleanup_requested_at=clock_timestamp(),cleanup_key=gen_random_uuid() where id=r.id;
 else raise exception 'Uncertain write requires operator reconciliation' using errcode='40001';end if;
 update tw_identity.data_submissions set revision=revision+1,updated_at=now() where id=d.id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,r.org_id,'attachment_removal_requested',d.id);
 return tw_identity.my_attachment_status(p_submission);
end $$;
-- Trusted worker reads exactly the requested object version. No browser access.
create function tw_identity.attachment_cleanup_target(p_res uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 select * into r from tw_identity.attachment_reservations where id=p_res and cleanup_requested_at is not null and released_at is null;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id and state in ('stored','committed') and generation is not null;
 if not found then raise exception 'Unknown generation' using errcode='42501';end if;
 return jsonb_build_object('reservationId',r.id,'cleanupKey',r.cleanup_key,'destinationId',r.destination_id,'objectId',r.object_id,'generation',t.generation);
end $$;
-- This service-only completion trusts the independently verified provider absence.
-- No timeout, client confirmation, delete request receipt or generic 404 suffices.
create function tw_identity.finish_attachment_cleanup(p_res uuid,p_key uuid,p_object uuid,p_generation text) returns void
language plpgsql security definer set search_path='' as $$
declare r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype; d tw_identity.data_submissions%rowtype;
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 select * into r from tw_identity.attachment_reservations where id=p_res;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.organizations where id=r.org_id for update;
 perform 1 from tw_identity.groups where org_id=r.org_id and id=r.group_id for update;
 select * into d from tw_identity.data_submissions where id=r.submission_id and status='draft' for update;
 if not found then raise exception 'Draft unavailable' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=r.destination_id for update;
 select * into strict r from tw_identity.attachment_reservations where id=p_res for update;
 select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id and state in ('stored','committed') for update;
 if not found or r.cleanup_key is null or r.cleanup_key is distinct from p_key or r.object_id is distinct from p_object or t.generation is distinct from p_generation then raise exception 'Cleanup evidence mismatch' using errcode='42501';end if;
 if r.released_at is not null then return;end if;
 update tw_identity.attachment_reservations set released_at=clock_timestamp(),release_reason='verified_absent' where id=r.id;
 update tw_identity.data_submissions set revision=revision+1,updated_at=now() where id=d.id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(r.applicant_id,r.org_id,'attachment_cleanup_completed',d.id);
end $$;
revoke all on function tw_identity.request_attachment_removal(uuid,uuid,integer,boolean),tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text) from public,anon,authenticated,tw_attachment_service;
grant execute on function tw_identity.request_attachment_removal(uuid,uuid,integer,boolean) to authenticated;
create function public.tw_d2_request_attachment_removal(p_submission uuid,p_res uuid,p_revision integer,p_confirm boolean) returns jsonb language sql security invoker set search_path='' as $$select tw_identity.request_attachment_removal(p_submission,p_res,p_revision,p_confirm)$$;
revoke all on function public.tw_d2_request_attachment_removal(uuid,uuid,integer,boolean) from public,anon,authenticated;
grant execute on function public.tw_d2_request_attachment_removal(uuid,uuid,integer,boolean) to authenticated;
-- Worker functions remain ungranted. A separate least-privilege cleanup worker and
-- authenticated provider deletion/absence adapter are mandatory before provisioning.
-- No cleanup worker role, login, membership or provider grants in D2.5.
revoke all on function tw_identity.reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.attachment_transfer_context(uuid,integer),tw_identity.my_attachment_status(uuid),tw_identity.require_committed_file_slots(uuid),tw_identity.data_draft_command(uuid,integer,text,jsonb),tw_identity.request_attachment_removal(uuid,uuid,integer,boolean),tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text),public.tw_d2_request_attachment_removal(uuid,uuid,integer,boolean) from tw_attachment_service;
do $guard$
declare f record; allowed boolean; r text;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function tw_identity.reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.attachment_transfer_context(uuid,integer),tw_identity.my_attachment_status(uuid),tw_identity.require_committed_file_slots(uuid),tw_identity.data_draft_command(uuid,integer,text,jsonb),tw_identity.request_attachment_removal(uuid,uuid,integer,boolean),tw_identity.attachment_cleanup_target(uuid),tw_identity.finish_attachment_cleanup(uuid,uuid,uuid,text),public.tw_d2_request_attachment_removal(uuid,uuid,integer,boolean) from service_role';
 end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='tw_identity' and p.proname in ('reserve_attachment','attachment_transfer_context','my_attachment_status','require_committed_file_slots','data_draft_command','request_attachment_removal','attachment_cleanup_target','finish_attachment_cleanup')) or (n.nspname='public' and p.proname='tw_d2_request_attachment_removal'))<>9 then raise exception 'D2 cleanup function inventory invalid';end if;
 for f in select p.oid,p.proname,p.prosecdef,n.nspname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where (n.nspname='tw_identity' and p.proname in ('reserve_attachment','attachment_transfer_context','my_attachment_status','require_committed_file_slots','data_draft_command','request_attachment_removal','attachment_cleanup_target','finish_attachment_cleanup')) or (n.nspname='public' and p.proname='tw_d2_request_attachment_removal') loop
  allowed:=f.proname in ('my_attachment_status','data_draft_command','request_attachment_removal','tw_d2_request_attachment_removal');
  if f.prosecdef<>(f.nspname='tw_identity') or has_function_privilege('anon',f.oid,'EXECUTE') or has_function_privilege('authenticated',f.oid,'EXECUTE')<>allowed or has_function_privilege('tw_attachment_service',f.oid,'EXECUTE') then raise exception 'D2 cleanup function boundary failed: %',f.proname;end if;
  if exists(select 1 from pg_roles where rolname='service_role') then
   if has_function_privilege('service_role',f.oid,'EXECUTE') then raise exception 'D2 cleanup service_role boundary failed: %',f.proname;end if;
  end if;
 end loop;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE'))<>4 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE') and p.oid not in ('tw_identity.service_reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text)'::regprocedure,'tw_identity.service_claim_attachment(uuid,uuid,integer)'::regprocedure,'tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'::regprocedure,'tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure)) then raise exception 'D2 cleanup changed transfer role allowlist';end if;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind='r' and (not c.relrowsecurity or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 cleanup private table boundary failed: %',r;end if;
  end if;
 end loop;
 if (select count(*) from information_schema.columns where table_schema='tw_identity' and table_name='attachment_reservations' and column_name in ('cleanup_requested_at','cleanup_key','released_at','release_reason'))<>4 or not exists(select 1 from pg_constraint where conrelid='tw_identity.attachment_reservations'::regclass and conname='attachment_cleanup_state' and convalidated) or not exists(select 1 from pg_index i join pg_class c on c.oid=i.indexrelid where i.indrelid='tw_identity.attachment_reservations'::regclass and c.relname='attachment_live_capacity' and i.indisvalid and i.indpred is not null) then raise exception 'D2 cleanup schema assertions failed';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled) then raise exception 'D2 cleanup requires all six gates disabled';end if;
end $guard$;
commit;
