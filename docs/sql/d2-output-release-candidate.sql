-- D2.15 candidate only. Apply after private output staging. No operational grants.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled) then raise exception 'D2 output release requires all twelve gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 output release requires restricted roles and no operational login';end if;
 if to_regclass('tw_identity.approval_output_releases') is not null or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('lock_output_draft','guard_released_output','guard_output_release_immutable','mark_output_for_cleanup','request_output_cleanup','bound_output_cleanup_target','finish_bound_output_cleanup','take_over_output_draft','output_ready_for_release','guard_output_release_insert','approve_and_release_output')) then raise exception 'D2 output release objects already exist';end if;
 if (select count(*) from pg_class where oid in ('tw_identity.approval_output_rule_versions'::regclass,'tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass) and relrowsecurity)<>3 or not exists(select 1 from pg_constraint where conrelid='tw_identity.approval_output_reservations'::regclass and conname='output_unclaimed_release_only' and convalidated) then raise exception 'D2 output staging prerequisite invalid';end if;
 if not exists(select 1 from pg_trigger where not tgisinternal and tgenabled='O' and tgname='approval_output_release_boundary' and tgrelid='tw_identity.data_case_workflow'::regclass and tgfoid='tw_identity.guard_approval_output_decision()'::regprocedure and tgtype=23) then raise exception 'D2 output approval guard missing';end if;
 if exists(select 1 from tw_identity.approval_output_drafts) or exists(select 1 from tw_identity.approval_output_reservations) then raise exception 'Existing staged output requires reconciliation before migration';end if;
end $guard$;
alter table tw_identity.approval_output_reservations
 drop constraint output_unclaimed_release_only,
 add column cleanup_key uuid unique,
 add column cleanup_requested_at timestamptz,
 add constraint output_cleanup_state check(
 (cleanup_key is null)=(cleanup_requested_at is null) and
 (cleanup_key is null or attempt_id is not null) and
 (released_at is null or attempt_id is null or (cleanup_key is not null and generation is not null))
 );
create table tw_identity.approval_output_releases(
 draft_id uuid primary key references tw_identity.approval_output_drafts(id),
 submission_id uuid not null unique references tw_identity.data_submissions(id),
 case_revision integer not null check(case_revision>0),
 draft_revision integer not null check(draft_revision>0),
 released_by uuid not null references tw_identity.principals(id),
 released_at timestamptz not null default now()
);
alter table tw_identity.approval_output_releases enable row level security;
revoke all on tw_identity.approval_output_releases from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Parent lock order: organization, group, submitted case, output draft, reservation, destination.
-- Used even after a case is rejected or the author loses access. No actor authority
-- implied: callers separately check staff or restricted cleanup-worker identity.
create function tw_identity.lock_output_draft(p_draft uuid) returns tw_identity.approval_output_drafts
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;s tw_identity.data_submissions%rowtype;
begin
 select * into d from tw_identity.approval_output_drafts where id=p_draft;
 if not found then raise exception 'Output unavailable' using errcode='42501';end if;
 select * into strict s from tw_identity.data_submissions where id=d.submission_id;
 perform 1 from tw_identity.organizations where id=s.org_id for update;
 perform 1 from tw_identity.groups where id=s.group_id and org_id=s.org_id for update;
 perform 1 from tw_identity.data_submissions where id=s.id for update;
 select * into strict d from tw_identity.approval_output_drafts where id=p_draft for update;
 if exists(select 1 from tw_identity.approval_output_releases where draft_id=d.id) then raise exception 'Released outputs are immutable' using errcode='42501';end if;
 return d;
end $$;
create or replace function tw_identity.output_draft_context(p_draft uuid,p_revision integer) returns tw_identity.approval_output_drafts
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;
begin
 select * into d from tw_identity.approval_output_drafts where id=p_draft and author_id=tw_identity.actor();
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform tw_identity.output_case_context(d.submission_id,d.case_revision);
 select * into strict d from tw_identity.approval_output_drafts where id=p_draft for update;
 if d.author_id is distinct from tw_identity.actor() or p_revision is distinct from d.revision then raise exception 'Output revision conflict' using errcode='40001';end if;
 return d;
end $$;
create or replace function tw_identity.output_transfer_context(p_draft uuid,p_res uuid,p_revision integer) returns tw_identity.approval_output_reservations
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;r tw_identity.approval_output_reservations%rowtype;q bigint;
begin
 d:=tw_identity.output_draft_context(p_draft,p_revision);
 select * into r from tw_identity.approval_output_reservations where id=p_res and draft_id=d.id for update;
 if not found or r.released_at is not null or r.cleanup_key is not null or r.expires_at<=clock_timestamp() then raise exception 'Output reservation unavailable' using errcode='40001';end if;
 select quota_bytes into q from tw_identity.attachment_destinations where id=r.destination_id for update;
 if not found or not tw_identity.configured_destination_accepts_new_files(r.destination_id) or tw_identity.destination_charged_bytes(r.destination_id)>q then raise exception 'Output destination unavailable' using errcode='42501';end if;
 return r;
end $$;
-- Freeze all output rows once release exists. No direct update or deletion grants.
create function tw_identity.guard_released_output() returns trigger language plpgsql security definer set search_path='' as $$
declare did uuid;
begin
 if tg_table_name='approval_output_drafts' then did:=old.id;
 elsif tg_op='INSERT' then did:=new.draft_id;
 else did:=old.draft_id;end if;
 if tg_table_name='approval_output_reservations' and tg_op='UPDATE' then
  if new.draft_id is distinct from old.draft_id or new.destination_id is distinct from old.destination_id or new.object_id is distinct from old.object_id then raise exception 'Output scope is immutable' using errcode='42501';end if;
 end if;
 if exists(select 1 from tw_identity.approval_output_releases where draft_id=did) then raise exception 'Released outputs are immutable' using errcode='42501';end if;
 if tg_op='DELETE' then return old;end if;
 return new;
end $$;
create trigger freeze_released_draft before update or delete on tw_identity.approval_output_drafts for each row execute function tw_identity.guard_released_output();
create trigger freeze_released_reservation before insert or update or delete on tw_identity.approval_output_reservations for each row execute function tw_identity.guard_released_output();
create function tw_identity.guard_output_release_immutable() returns trigger language plpgsql set search_path='' as $$
begin raise exception 'Output release is immutable' using errcode='42501';end $$;
create trigger output_release_immutable before update or delete on tw_identity.approval_output_releases for each row execute function tw_identity.guard_output_release_immutable();
-- Rejection or explicit staff removal. Never-claimed rows can release immediately;
-- unknown and known claimed writes retain their charge until verified absence.
create function tw_identity.mark_output_for_cleanup(p_draft uuid,p_res uuid default null) returns void
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;r tw_identity.approval_output_reservations%rowtype;
begin
 d:=tw_identity.lock_output_draft(p_draft);
 for r in select * from tw_identity.approval_output_reservations where draft_id=d.id and released_at is null and (p_res is null or id=p_res) order by id for update loop
  perform 1 from tw_identity.attachment_destinations where id=r.destination_id for update;
  if r.attempt_id is null then
   update tw_identity.approval_output_reservations set released_at=clock_timestamp() where id=r.id;
  else
   update tw_identity.approval_output_reservations set cleanup_key=coalesce(cleanup_key,gen_random_uuid()),cleanup_requested_at=coalesce(cleanup_requested_at,clock_timestamp()) where id=r.id;
  end if;
 end loop;
end $$;
create function tw_identity.request_output_cleanup(p_draft uuid,p_res uuid,p_revision integer) returns void
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;s tw_identity.data_submissions%rowtype;a uuid:=tw_identity.actor();r text;
begin
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled) then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 d:=tw_identity.lock_output_draft(p_draft);
 select * into strict s from tw_identity.data_submissions where id=d.submission_id;
 perform tw_identity.group_directory_lock(s.org_id,a);
 r:=tw_identity.data_staff_role(s.org_id,s.group_id,a);
 if a=s.applicant_id or r is null or (r not in ('Owner','Manager') and not (d.author_id=a and r in ('Processor','Approver'))) then raise exception 'Access denied' using errcode='42501';end if;
 if d.revision is distinct from p_revision then raise exception 'Output revision conflict' using errcode='40001';end if;
 if p_res is null or not exists(select 1 from tw_identity.approval_output_reservations where id=p_res and draft_id=d.id and released_at is null) then raise exception 'Output unavailable' using errcode='42501';end if;
 perform tw_identity.mark_output_for_cleanup(d.id,p_res);
 update tw_identity.approval_output_drafts set revision=revision+1 where id=d.id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,s.org_id,'output_cleanup_requested',s.id);
end $$;
-- Separate bound worker functions. Only known generation, exact pending target.
-- No provider operation performed by SQL. Unknown generation remains charged.
create function tw_identity.bound_output_cleanup_target(p_res uuid,p_destination uuid,p_fingerprint text,p_mode text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;
begin
 perform tw_identity.require_bound_storage_cleanup(p_destination,p_fingerprint,p_mode);
 select * into r from tw_identity.approval_output_reservations where id=p_res and destination_id=p_destination;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 d:=tw_identity.lock_output_draft(r.draft_id);
 select * into strict r from tw_identity.approval_output_reservations where id=p_res and draft_id=d.id for update;
 if r.destination_id is distinct from p_destination or r.cleanup_key is null or r.generation is null or r.released_at is not null then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 return jsonb_build_object('reservationId',r.id,'cleanupKey',r.cleanup_key,'destinationId',r.destination_id,'objectId',r.object_id,'generation',r.generation);
end $$;
create function tw_identity.finish_bound_output_cleanup(p_res uuid,p_key uuid,p_object uuid,p_generation text,p_destination uuid,p_fingerprint text,p_mode text) returns void
language plpgsql security definer set search_path='' as $$
declare r tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;
begin
 perform tw_identity.require_bound_storage_cleanup(p_destination,p_fingerprint,p_mode);
 select * into r from tw_identity.approval_output_reservations where id=p_res and destination_id=p_destination;
 if not found then raise exception 'Cleanup unavailable' using errcode='42501';end if;
 d:=tw_identity.lock_output_draft(r.draft_id);
 select * into strict r from tw_identity.approval_output_reservations where id=p_res and draft_id=d.id for update;
 if r.destination_id is distinct from p_destination or r.cleanup_key is null or r.generation is null or r.cleanup_key is distinct from p_key or r.object_id is distinct from p_object or r.generation is distinct from p_generation then raise exception 'Cleanup mismatch' using errcode='42501';end if;
 if r.released_at is not null then return;end if;
 perform 1 from tw_identity.attachment_destinations where id=r.destination_id for update;
 update tw_identity.approval_output_reservations set released_at=clock_timestamp() where id=r.id;
 update tw_identity.approval_output_drafts set revision=revision+1 where id=d.id;
end $$;
-- Owner/Manager takes ownership only after ALL old reservations are released.
-- Old draft ID remains for audit; old keys cannot be reused; no files are inherited.
create function tw_identity.take_over_output_draft(p_draft uuid,p_case_revision integer,p_revision integer,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;s tw_identity.data_submissions%rowtype;a uuid:=tw_identity.actor();
begin
 d:=tw_identity.lock_output_draft(p_draft);
 s:=tw_identity.output_case_context(d.submission_id,p_case_revision);
 if tw_identity.data_staff_role(s.org_id,s.group_id,a) not in ('Owner','Manager') or p_confirm is distinct from true then raise exception 'Takeover denied' using errcode='42501';end if;
 if d.revision is distinct from p_revision or exists(select 1 from tw_identity.approval_output_reservations where draft_id=d.id and released_at is null) then raise exception 'Resolve output reservations before takeover' using errcode='40001';end if;
 update tw_identity.approval_output_drafts set author_id=a,case_revision=s.revision,revision=revision+1 where id=d.id returning * into d;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(a,s.org_id,'output_draft_taken_over',s.id);
 return jsonb_build_object('draftId',d.id,'submissionId',s.id,'caseRevision',d.case_revision,'revision',d.revision);
end $$;
-- Validate every live reservation and per-slot counts against immutable policy.
create function tw_identity.output_ready_for_release(p_draft uuid,p_slots jsonb,p_destination uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select p_draft is not null and p_destination is not null and p_slots is not null and jsonb_typeof(p_slots)='array' and jsonb_array_length(p_slots)>0 and not exists(
 select 1 from tw_identity.approval_output_reservations r where r.draft_id=p_draft and r.released_at is null and
 (r.cleanup_key is not null or r.committed_at is null or r.attachment_id is null or r.generation is null or r.destination_id<>p_destination or
 not exists(select 1 from jsonb_array_elements(p_slots) s where (s->>'slotId')::uuid=r.slot_id and r.expected_bytes<=coalesce((s->>'maxBytes')::bigint,9223372036854775807::bigint) and (s->'allowedMimeTypes' ? r.expected_mime))))
 and not exists(
 select 1 from jsonb_array_elements(p_slots) s where
 (select count(*) from tw_identity.approval_output_reservations r where r.draft_id=p_draft and r.slot_id=(s->>'slotId')::uuid and r.released_at is null)
 not between (s->>'minFiles')::bigint and coalesce((s->>'maxFiles')::bigint,9223372036854775807::bigint))
$$;
-- Defend the immutable release record itself, not just its caller.
create function tw_identity.guard_output_release_insert() returns trigger language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;s tw_identity.data_submissions%rowtype;v tw_identity.approval_output_rule_versions%rowtype;
begin
 d:=tw_identity.lock_output_draft(new.draft_id);
 select * into strict s from tw_identity.data_submissions where id=d.submission_id;
 select * into v from tw_identity.approval_output_rule_versions where org_id=s.org_id and group_id=s.group_id and rule_version=s.rule_version;
 if not found or v.policy='status_only' or new.submission_id is distinct from s.id or d.case_revision is distinct from s.revision or new.case_revision is distinct from s.revision or new.draft_revision is distinct from d.revision or new.released_by=s.applicant_id or not exists(select 1 from tw_identity.data_case_workflow where submission_id=s.id and state='in_review' and decision is null) or not tw_identity.output_ready_for_release(d.id,v.slots,v.destination_id) then raise exception 'Invalid output release' using errcode='42501';end if;
 return new;
end $$;
create trigger validate_output_release_insert before insert on tw_identity.approval_output_releases for each row execute function tw_identity.guard_output_release_insert();
revoke all on function tw_identity.guard_output_release_insert() from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
create function tw_identity.approve_and_release_output(p_draft uuid,p_case_revision integer,p_revision integer,p_reason text,p_confirm boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;s tw_identity.data_submissions%rowtype;v tw_identity.approval_output_rule_versions%rowtype;a uuid:=tw_identity.actor();q bigint;
begin
 d:=tw_identity.lock_output_draft(p_draft);
 s:=tw_identity.output_case_context(d.submission_id,p_case_revision);
 if tw_identity.data_staff_role(s.org_id,s.group_id,a) not in ('Owner','Manager','Approver') or p_confirm is distinct from true then raise exception 'Approval denied' using errcode='42501';end if;
 if d.case_revision is distinct from s.revision or d.revision is distinct from p_revision then raise exception 'Output revision conflict' using errcode='40001';end if;
 select * into strict v from tw_identity.approval_output_rule_versions where org_id=s.org_id and group_id=s.group_id and rule_version=s.rule_version;
 select quota_bytes into q from tw_identity.attachment_destinations where id=v.destination_id for update;
 if not found or not tw_identity.configured_destination_accepts_new_files(v.destination_id) or tw_identity.destination_charged_bytes(v.destination_id)>q or not tw_identity.output_ready_for_release(d.id,v.slots,v.destination_id) then raise exception 'Output not ready' using errcode='40001';end if;
 -- The release row and case approval are committed or rolled back together.
 insert into tw_identity.approval_output_releases(draft_id,submission_id,case_revision,draft_revision,released_by) values(d.id,s.id,s.revision,d.revision,a);
 return tw_identity.data_staff_command(s.org_id,s.group_id,s.id,s.revision,'approve',p_reason);
end $$;
create or replace function tw_identity.guard_approval_output_decision() returns trigger language plpgsql security definer set search_path='' as $$
declare d uuid;
begin
 if new.decision='approved' and exists(select 1 from tw_identity.data_submissions r join tw_identity.approval_output_rule_versions v on v.org_id=r.org_id and v.group_id=r.group_id and v.rule_version=r.rule_version where r.id=new.submission_id and v.policy<>'status_only') and not exists(select 1 from tw_identity.approval_output_releases where submission_id=new.submission_id) then raise exception 'Verified output release required' using errcode='42501';end if;
 if new.decision='rejected' then
  select id into d from tw_identity.approval_output_drafts where submission_id=new.submission_id;
  if found then perform tw_identity.mark_output_for_cleanup(d,null);end if;
 end if;
 return new;
end $$;
revoke all on function tw_identity.lock_output_draft(uuid),tw_identity.guard_released_output(),tw_identity.guard_output_release_immutable(),tw_identity.mark_output_for_cleanup(uuid,uuid),tw_identity.request_output_cleanup(uuid,uuid,integer),tw_identity.bound_output_cleanup_target(uuid,uuid,text,text),tw_identity.finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text),tw_identity.take_over_output_draft(uuid,integer,integer,boolean),tw_identity.output_ready_for_release(uuid,jsonb,uuid),tw_identity.approve_and_release_output(uuid,integer,integer,text,boolean) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- No new service/worker grants, HTTP exposure or gate changes in this increment.
-- Output release and cleanup remain internal; no operational grants.
revoke all on function tw_identity.lock_output_draft(uuid),tw_identity.guard_released_output(),tw_identity.guard_output_release_immutable(),tw_identity.mark_output_for_cleanup(uuid,uuid),tw_identity.request_output_cleanup(uuid,uuid,integer),tw_identity.bound_output_cleanup_target(uuid,uuid,text,text),tw_identity.finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text),tw_identity.take_over_output_draft(uuid,integer,integer,boolean),tw_identity.output_ready_for_release(uuid,jsonb,uuid),tw_identity.guard_output_release_insert(),tw_identity.approve_and_release_output(uuid,integer,integer,text,boolean),tw_identity.output_draft_context(uuid,integer),tw_identity.output_transfer_context(uuid,uuid,integer),tw_identity.guard_approval_output_decision() from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.approval_output_releases from service_role';
  execute 'revoke all on function tw_identity.lock_output_draft(uuid),tw_identity.guard_released_output(),tw_identity.guard_output_release_immutable(),tw_identity.mark_output_for_cleanup(uuid,uuid),tw_identity.request_output_cleanup(uuid,uuid,integer),tw_identity.bound_output_cleanup_target(uuid,uuid,text,text),tw_identity.finish_bound_output_cleanup(uuid,uuid,uuid,text,uuid,text,text),tw_identity.take_over_output_draft(uuid,integer,integer,boolean),tw_identity.output_ready_for_release(uuid,jsonb,uuid),tw_identity.guard_output_release_insert(),tw_identity.approve_and_release_output(uuid,integer,integer,text,boolean),tw_identity.output_draft_context(uuid,integer),tw_identity.output_transfer_context(uuid,uuid,integer),tw_identity.guard_approval_output_decision() from service_role';
 end if;
 if not exists(select 1 from pg_class where oid='tw_identity.approval_output_releases'::regclass and relkind='r' and relrowsecurity) then raise exception 'D2 output release RLS missing';end if;
 if (select count(*) from pg_constraint where conrelid='tw_identity.approval_output_releases'::regclass and convalidated)<>7 or (select count(*) from pg_constraint where conrelid='tw_identity.approval_output_reservations'::regclass and convalidated)<>14 or not exists(select 1 from pg_constraint where conrelid='tw_identity.approval_output_reservations'::regclass and conname='output_cleanup_state' and convalidated) or exists(select 1 from pg_constraint where conrelid='tw_identity.approval_output_reservations'::regclass and conname='output_unclaimed_release_only') then raise exception 'D2 output release constraints invalid';end if;
 if (select count(*) from information_schema.columns where table_schema='tw_identity' and table_name='approval_output_reservations' and ((column_name='cleanup_key' and data_type='uuid') or (column_name='cleanup_requested_at' and data_type='timestamp with time zone')))<>2 then raise exception 'D2 output cleanup columns invalid';end if;
 if (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and ((t.tgname='freeze_released_draft' and t.tgrelid='tw_identity.approval_output_drafts'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=27) or (t.tgname='freeze_released_reservation' and t.tgrelid='tw_identity.approval_output_reservations'::regclass and t.tgfoid='tw_identity.guard_released_output()'::regprocedure and t.tgtype=31) or (t.tgname='output_release_immutable' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_immutable()'::regprocedure and t.tgtype=27) or (t.tgname='validate_output_release_insert' and t.tgrelid='tw_identity.approval_output_releases'::regclass and t.tgfoid='tw_identity.guard_output_release_insert()'::regprocedure and t.tgtype=7) or (t.tgname='approval_output_release_boundary' and t.tgrelid='tw_identity.data_case_workflow'::regclass and t.tgfoid='tw_identity.guard_approval_output_decision()'::regprocedure and t.tgtype=23)))<>5 then raise exception 'D2 output release trigger binding invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('lock_output_draft','guard_released_output','guard_output_release_immutable','mark_output_for_cleanup','request_output_cleanup','bound_output_cleanup_target','finish_bound_output_cleanup','take_over_output_draft','output_ready_for_release','guard_output_release_insert','approve_and_release_output','output_draft_context','output_transfer_context','guard_approval_output_decision'))<>14 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('lock_output_draft','guard_released_output','guard_output_release_immutable','mark_output_for_cleanup','request_output_cleanup','bound_output_cleanup_target','finish_bound_output_cleanup','take_over_output_draft','output_ready_for_release','guard_output_release_insert','approve_and_release_output')) then raise exception 'D2 output release function inventory invalid';end if;
 for f in select p.oid,p.proname,p.prosecdef from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('lock_output_draft','guard_released_output','guard_output_release_immutable','mark_output_for_cleanup','request_output_cleanup','bound_output_cleanup_target','finish_bound_output_cleanup','take_over_output_draft','output_ready_for_release','guard_output_release_insert','approve_and_release_output','output_draft_context','output_transfer_context','guard_approval_output_decision') loop
  if f.prosecdef<>(f.proname<>'guard_output_release_immutable') then raise exception 'D2 output release definer boundary invalid: %',f.proname;end if;
  foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
   if exists(select 1 from pg_roles where rolname=r) then
    if has_function_privilege(r,f.oid,'EXECUTE') then raise exception 'D2 output release function exposed: % %',r,f.proname;end if;
   end if;
  end loop;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if has_any_column_privilege(r,'tw_identity.approval_output_releases','SELECT,INSERT,UPDATE,REFERENCES') then raise exception 'D2 output release column access exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 output release relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 output release auth relation boundary failed';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE')) is distinct from array['attachment_bind_runtime','attachment_runtime_preflight','commit_verified_attachment','record_attachment_stored','service_attachment_read_target','service_claim_attachment','service_file_command','service_file_control','service_file_create','service_file_form','service_open_file_intake','service_reserve_attachment'] then raise exception 'D2 output release service allowlist invalid';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE')) is distinct from array['bound_storage_cleanup_target','finish_bound_storage_cleanup'] then raise exception 'D2 output release worker allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled) then raise exception 'D2 output release changed disabled gates';end if;
 if exists(select 1 from tw_identity.approval_output_releases) then raise exception 'D2 release registry must start empty';end if;
 if tw_identity.output_ready_for_release(null::uuid,'[]'::jsonb,null::uuid) is distinct from false or tw_identity.output_ready_for_release('70000000-0000-4000-8000-000000000001'::uuid,'[{"slotId":"70000000-0000-4000-8000-000000000002","minFiles":1,"maxFiles":1,"maxBytes":1024,"allowedMimeTypes":["application/pdf"]}]'::jsonb,'70000000-0000-4000-8000-000000000003'::uuid) is distinct from false then raise exception 'D2 output release incomplete readiness accepted';end if;
 begin
  perform tw_identity.lock_output_draft(null::uuid);
  raise exception 'D2 output release absent draft accepted';
 exception when insufficient_privilege then null;
 end;
 begin
  perform tw_identity.bound_output_cleanup_target(null::uuid,null::uuid,null::text,'talaworks_managed');
  raise exception 'D2 output release unauthorized worker accepted';
 exception when insufficient_privilege then null;
 end;
end $guard$;
commit;
