-- D2.14. Private staging candidate; no operational grants until output cleanup/release.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $guard$
begin
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled) then raise exception 'D2 output staging requires all twelve gates disabled';end if;
 if (select count(*) from pg_roles where rolname in ('tw_attachment_service','tw_attachment_cleanup') and not rolcanlogin and not rolinherit and not rolsuper and not rolcreatedb and not rolcreaterole and not rolreplication and not rolbypassrls)<>2 or exists(select 1 from pg_roles where rolname in ('tw_attachment_api_login','tw_attachment_cleanup_login')) then raise exception 'D2 output staging requires restricted roles and no operational login';end if;
 if to_regclass('tw_identity.approval_output_drafts') is not null or to_regclass('tw_identity.approval_output_reservations') is not null or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('tw_identity','public') and p.proname in ('destination_charged_bytes','output_case_context','create_output_draft','output_draft_context','reserve_output_attachment','output_transfer_context','claim_output_attachment','record_output_stored','commit_verified_output','cancel_unclaimed_output')) then raise exception 'D2 output staging objects already exist';end if;
 if not exists(select 1 from pg_class where oid='tw_identity.approval_output_rule_versions'::regclass and relrowsecurity) or (select count(*) from pg_trigger t where not t.tgisinternal and t.tgenabled='O' and ((t.tgname='approval_output_rule_immutable' and t.tgrelid='tw_identity.approval_output_rule_versions'::regclass and t.tgfoid='tw_identity.guard_approval_output_rule()'::regprocedure) or (t.tgname='approval_output_release_boundary' and t.tgrelid='tw_identity.data_case_workflow'::regclass and t.tgfoid='tw_identity.guard_approval_output_decision()'::regprocedure)))<>2 then raise exception 'D2 output staging requires approval output guards';end if;
end $guard$;
create table tw_identity.approval_output_drafts(
 id uuid primary key default gen_random_uuid(),
 submission_id uuid not null unique references tw_identity.data_submissions(id),
 author_id uuid not null references tw_identity.principals(id),
 case_revision integer not null check(case_revision>0),
 revision integer not null default 1 check(revision>0),
 created_at timestamptz not null default now()
);
create table tw_identity.approval_output_reservations(
 id uuid primary key default gen_random_uuid(),
 draft_id uuid not null references tw_identity.approval_output_drafts(id),
 destination_id uuid not null references tw_identity.attachment_destinations(id),
 slot_id uuid not null,request_key uuid not null,
 object_id uuid not null unique default gen_random_uuid(),
 expected_bytes bigint not null check(expected_bytes between 1 and 10485760),
 expected_mime text not null check(expected_mime in ('application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain')),
 expected_sha256 text not null check(expected_sha256 ~ '^[a-f0-9]{64}$'),
 expires_at timestamptz not null,
 attempt_id uuid unique,
 claim_revision integer,
 generation text check(length(generation) between 1 and 512 and generation !~ '[^A-Za-z0-9._-]'),
 committed_at timestamptz,
 attachment_id uuid unique,
 released_at timestamptz,
 unique(draft_id,request_key),
 check((attempt_id is null and claim_revision is null and generation is null and committed_at is null and attachment_id is null)
 or (attempt_id is not null and claim_revision is not null and ((committed_at is null and attachment_id is null) or (committed_at is not null and attachment_id is not null and generation is not null)))),
 -- Only never-claimed reservations may be cancelled in this increment.
 constraint output_unclaimed_release_only check(released_at is null or attempt_id is null)
);
create index output_reservations_destination on tw_identity.approval_output_reservations(destination_id) where released_at is null;
alter table tw_identity.approval_output_drafts enable row level security;
alter table tw_identity.approval_output_reservations enable row level security;
revoke all on tw_identity.approval_output_drafts,tw_identity.approval_output_reservations from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- All reservation writers lock the same destination row before calculating capacity.
-- Unknown, expired and committed writes stay charged until an authorized release.
create function tw_identity.destination_charged_bytes(p_destination uuid) returns numeric
language sql stable security definer set search_path='' as $$
 select coalesce((select sum(expected_bytes) from tw_identity.attachment_reservations where destination_id=p_destination and released_at is null),0)
 + coalesce((select sum(expected_bytes) from tw_identity.approval_output_reservations where destination_id=p_destination and released_at is null),0)
$$;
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
 used:=tw_identity.destination_charged_bytes(dst.id);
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
 if not found or not tw_identity.configured_destination_accepts_new_files(r.destination_id) then raise exception 'Destination unavailable' using errcode='42501';end if;
 used:=tw_identity.destination_charged_bytes(r.destination_id);
 if r.released_at is not null or r.cleanup_requested_at is not null or used>q or r.expires_at<=clock_timestamp() then raise exception 'Reservation unavailable' using errcode='40001';end if;
 return r;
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
 where x.org_id=p_org and x.group_id=p_group and x.rule_version=v.version and tw_identity.configured_destination_accepts_new_files(d.id) and d.enabled and d.verified_at is not null and d.id=any(p_destinations)
 and d.quota_bytes>tw_identity.destination_charged_bytes(d.id));
 return jsonb_build_object('organizationId',p_org,'groupId',p_group,'revision',(g->>'revision')::integer,'status',g->>'status','publishedVersion',v.version,
 'repeatPolicy',v.repeat_policy,'intakeMode','files','canOpen',g->>'myRole'='Owner' and g->>'status'='paused' and ready,'canPause',false);
end $$;
-- Staff must be assigned to the actual group; no applicant/self processing.
-- Parent lock order matches existing case and applicant commands.
create function tw_identity.output_case_context(p_submission uuid,p_case_revision integer) returns tw_identity.data_submissions
language plpgsql security definer set search_path='' as $$
declare a uuid:=tw_identity.actor();r tw_identity.data_submissions%rowtype;v_role text;
begin
 perform tw_identity.require_data_processing();
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and approval_output_enabled and attachment_reservations_enabled and attachment_transfers_enabled) then raise exception 'Output staging unavailable' using errcode='42501';end if;
 select * into r from tw_identity.data_submissions where id=p_submission and status='submitted';
 if not found or r.applicant_id=a then raise exception 'Access denied' using errcode='42501';end if;
 perform tw_identity.group_directory_lock(r.org_id,a);
 perform 1 from tw_identity.groups where org_id=r.org_id and id=r.group_id and status<>'archived' for update;
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 v_role:=tw_identity.data_staff_role(r.org_id,r.group_id,a);
 if v_role is null or v_role not in ('Owner','Manager','Processor','Approver') then raise exception 'Access denied' using errcode='42501';end if;
 select * into strict r from tw_identity.data_submissions where id=p_submission and status='submitted' for update;
 if r.revision is distinct from p_case_revision then raise exception 'Case revision conflict' using errcode='40001';end if;
 if not exists(select 1 from tw_identity.data_case_workflow where submission_id=r.id and state='in_review' and decision is null) or not exists(select 1 from tw_identity.approval_output_rule_versions where org_id=r.org_id and group_id=r.group_id and rule_version=r.rule_version and policy<>'status_only') then raise exception 'Output staging unavailable' using errcode='42501';end if;
 return r;
end $$;
create function tw_identity.create_output_draft(p_submission uuid,p_case_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.data_submissions%rowtype;d tw_identity.approval_output_drafts%rowtype;v tw_identity.approval_output_rule_versions%rowtype;a uuid:=tw_identity.actor();
begin
 r:=tw_identity.output_case_context(p_submission,p_case_revision);
 select * into strict v from tw_identity.approval_output_rule_versions where group_id=r.group_id and rule_version=r.rule_version;
 if not tw_identity.configured_destination_accepts_new_files(v.destination_id) then raise exception 'Output destination unavailable' using errcode='42501';end if;
 insert into tw_identity.approval_output_drafts(submission_id,author_id,case_revision) values(r.id,a,r.revision) on conflict(submission_id) do nothing;
 select * into strict d from tw_identity.approval_output_drafts where submission_id=r.id for update;
 if d.author_id<>a or d.case_revision<>r.revision then raise exception 'Output draft unavailable' using errcode='42501';end if;
 return jsonb_build_object('draftId',d.id,'submissionId',r.id,'caseRevision',d.case_revision,'revision',d.revision,'policy',v.policy,'slots',v.slots);
end $$;
create function tw_identity.output_draft_context(p_draft uuid,p_revision integer) returns tw_identity.approval_output_drafts
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;
begin
 select * into d from tw_identity.approval_output_drafts where id=p_draft and author_id=tw_identity.actor();
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform tw_identity.output_case_context(d.submission_id,d.case_revision);
 select * into strict d from tw_identity.approval_output_drafts where id=p_draft for update;
 if p_revision is distinct from d.revision then raise exception 'Output revision conflict' using errcode='40001';end if;
 return d;
end $$;
create function tw_identity.reserve_output_attachment(p_draft uuid,p_revision integer,p_slot uuid,p_key uuid,p_bytes bigint,p_mime text,p_sha256 text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;v tw_identity.approval_output_rule_versions%rowtype;dst tw_identity.attachment_destinations%rowtype;r tw_identity.approval_output_reservations%rowtype;slot jsonb;
begin
 if p_slot is null or p_key is null or p_bytes is null or p_bytes not between 1 and 10485760 or p_mime is null or p_sha256 is null or p_sha256 !~ '^[a-f0-9]{64}$' then raise exception 'Invalid output reservation' using errcode='22023';end if;
 d:=tw_identity.output_draft_context(p_draft,p_revision);
 select v0.* into strict v from tw_identity.approval_output_rule_versions v0 join tw_identity.data_submissions s on s.org_id=v0.org_id and s.group_id=v0.group_id and s.rule_version=v0.rule_version where s.id=d.submission_id;
 select f into slot from jsonb_array_elements(v.slots) f where (f->>'slotId')::uuid=p_slot;
 if not found or p_bytes>coalesce((slot->>'maxBytes')::bigint,9223372036854775807::bigint) or not (slot->'allowedMimeTypes' ? p_mime) then raise exception 'Slot constraints' using errcode='22023';end if;
 select * into dst from tw_identity.attachment_destinations where id=v.destination_id and org_id=v.org_id and group_id=v.group_id for update;
 if not found or not tw_identity.configured_destination_accepts_new_files(dst.id) then raise exception 'Output destination unavailable' using errcode='42501';end if;
 select * into r from tw_identity.approval_output_reservations where draft_id=d.id and request_key=p_key;
 if found then
  if r.released_at is not null or r.attempt_id is not null or r.expires_at<=clock_timestamp() or r.slot_id<>p_slot or r.expected_bytes<>p_bytes or r.expected_mime<>p_mime or r.expected_sha256<>p_sha256 then raise exception 'Output reservation conflict' using errcode='40001';end if;
 else
  if (select count(*) from tw_identity.approval_output_reservations where draft_id=d.id and slot_id=p_slot and released_at is null)>=coalesce((slot->>'maxFiles')::bigint,9223372036854775807::bigint) or tw_identity.destination_charged_bytes(dst.id)+p_bytes>dst.quota_bytes then raise exception 'Output capacity exceeded' using errcode='40001';end if;
  insert into tw_identity.approval_output_reservations(draft_id,destination_id,slot_id,request_key,expected_bytes,expected_mime,expected_sha256,expires_at)
  values(d.id,dst.id,p_slot,p_key,p_bytes,p_mime,p_sha256,clock_timestamp()+interval '5 minutes') returning * into r;
 end if;
 return jsonb_build_object('reservationId',r.id,'draftId',d.id,'submissionId',d.submission_id,'slotId',r.slot_id,'bytes',r.expected_bytes,'mime',r.expected_mime,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint);
end $$;
create function tw_identity.output_transfer_context(p_draft uuid,p_res uuid,p_revision integer) returns tw_identity.approval_output_reservations
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;r tw_identity.approval_output_reservations%rowtype;q bigint;
begin
 d:=tw_identity.output_draft_context(p_draft,p_revision);
 select * into r from tw_identity.approval_output_reservations where id=p_res and draft_id=d.id for update;
 if not found or r.released_at is not null or r.expires_at<=clock_timestamp() then raise exception 'Output reservation unavailable' using errcode='40001';end if;
 select quota_bytes into q from tw_identity.attachment_destinations where id=r.destination_id for update;
 if not found or not tw_identity.configured_destination_accepts_new_files(r.destination_id) or tw_identity.destination_charged_bytes(r.destination_id)>q then raise exception 'Output destination unavailable' using errcode='42501';end if;
 return r;
end $$;
create function tw_identity.claim_output_attachment(p_draft uuid,p_res uuid,p_revision integer) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.approval_output_reservations%rowtype;
begin
 r:=tw_identity.output_transfer_context(p_draft,p_res,p_revision);
 update tw_identity.approval_output_reservations set attempt_id=gen_random_uuid(),claim_revision=p_revision where id=r.id and attempt_id is null returning * into r;
 if not found then raise exception 'Output transfer already claimed' using errcode='40001';end if;
 return jsonb_build_object('reservationId',r.id,'draftId',r.draft_id,'submissionId',(select submission_id from tw_identity.approval_output_drafts where id=r.draft_id),'slotId',r.slot_id,'destinationId',r.destination_id,'draftRevision',p_revision,'attemptId',r.attempt_id,'objectId',r.object_id,'expectedBytes',r.expected_bytes,'expectedSha256',r.expected_sha256,'expectedMime',r.expected_mime,'allowedMimeTypes',jsonb_build_array(r.expected_mime),'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint);
end $$;
create function tw_identity.record_output_stored(p_res uuid,p_attempt uuid,p_object uuid,p_generation text) returns void
language plpgsql security definer set search_path='' as $$
begin
 if p_generation is null or length(p_generation) not between 1 and 512 or p_generation ~ '[^A-Za-z0-9._-]' then raise exception 'Invalid generation' using errcode='22023';end if;
 update tw_identity.approval_output_reservations set generation=p_generation where id=p_res and attempt_id=p_attempt and object_id=p_object and generation is null and released_at is null;
 if not found and not exists(select 1 from tw_identity.approval_output_reservations where id=p_res and attempt_id=p_attempt and object_id=p_object and generation=p_generation and released_at is null) then raise exception 'Unknown output transfer' using errcode='40001';end if;
end $$;
create function tw_identity.commit_verified_output(p_draft uuid,p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;
begin
 r:=tw_identity.output_transfer_context(p_draft,p_res,p_revision);
 if r.attempt_id is null or r.generation is null or r.committed_at is not null or r.claim_revision is distinct from p_revision or r.attempt_id is distinct from p_attempt or r.object_id is distinct from p_object or r.generation is distinct from p_generation or r.expected_bytes is distinct from p_bytes or r.expected_sha256 is distinct from p_sha256 or r.expected_mime is distinct from p_mime then raise exception 'Output verification mismatch' using errcode='42501';end if;
 update tw_identity.approval_output_reservations set committed_at=clock_timestamp(),attachment_id=gen_random_uuid() where id=r.id returning * into r;
 update tw_identity.approval_output_drafts set revision=revision+1 where id=p_draft returning * into d;
 return jsonb_build_object('attachmentId',r.attachment_id,'draftId',d.id,'submissionId',d.submission_id,'slotId',r.slot_id,'revision',d.revision,'bytes',r.expected_bytes,'mime',r.expected_mime);
end $$;
create function tw_identity.cancel_unclaimed_output(p_draft uuid,p_res uuid,p_revision integer) returns void
language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype;r tw_identity.approval_output_reservations%rowtype;
begin
 d:=tw_identity.output_draft_context(p_draft,p_revision);
 select * into r from tw_identity.approval_output_reservations where id=p_res and draft_id=d.id for update;
 if not found or r.attempt_id is not null then raise exception 'Output cleanup required' using errcode='42501';end if;
 perform 1 from tw_identity.attachment_destinations where id=r.destination_id for update;
 update tw_identity.approval_output_reservations set released_at=clock_timestamp() where id=r.id and released_at is null;
end $$;
revoke all on function tw_identity.destination_charged_bytes(uuid),tw_identity.output_case_context(uuid,integer),tw_identity.create_output_draft(uuid,integer),tw_identity.output_draft_context(uuid,integer),tw_identity.reserve_output_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.output_transfer_context(uuid,uuid,integer),tw_identity.claim_output_attachment(uuid,uuid,integer),tw_identity.record_output_stored(uuid,uuid,uuid,text),tw_identity.commit_verified_output(uuid,uuid,uuid,integer,uuid,text,bigint,text,text),tw_identity.cancel_unclaimed_output(uuid,uuid,integer) from public,anon,authenticated,tw_attachment_service,tw_attachment_cleanup;
-- Intentionally no operational grants. Existing approval boundary remains unchanged.
-- Keep all output staging commands internal; retain only existing file-control access.
revoke all on function tw_identity.destination_charged_bytes(uuid),tw_identity.output_case_context(uuid,integer),tw_identity.create_output_draft(uuid,integer),tw_identity.output_draft_context(uuid,integer),tw_identity.reserve_output_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.output_transfer_context(uuid,uuid,integer),tw_identity.claim_output_attachment(uuid,uuid,integer),tw_identity.record_output_stored(uuid,uuid,uuid,text),tw_identity.commit_verified_output(uuid,uuid,uuid,integer,uuid,text,bigint,text,text),tw_identity.cancel_unclaimed_output(uuid,uuid,integer),tw_identity.reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.attachment_transfer_context(uuid,integer),tw_identity.service_file_control(uuid,uuid,uuid[]) from public,anon,authenticated,tw_attachment_cleanup;
do $guard$
declare r text; f record;
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on tw_identity.approval_output_drafts,tw_identity.approval_output_reservations from service_role';
  execute 'revoke all on function tw_identity.destination_charged_bytes(uuid),tw_identity.output_case_context(uuid,integer),tw_identity.create_output_draft(uuid,integer),tw_identity.output_draft_context(uuid,integer),tw_identity.reserve_output_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.output_transfer_context(uuid,uuid,integer),tw_identity.claim_output_attachment(uuid,uuid,integer),tw_identity.record_output_stored(uuid,uuid,uuid,text),tw_identity.commit_verified_output(uuid,uuid,uuid,integer,uuid,text,bigint,text,text),tw_identity.cancel_unclaimed_output(uuid,uuid,integer),tw_identity.reserve_attachment(uuid,integer,uuid,uuid,bigint,text,text),tw_identity.attachment_transfer_context(uuid,integer),tw_identity.service_file_control(uuid,uuid,uuid[]) from service_role';
 end if;
 if (select count(*) from pg_class where oid in ('tw_identity.approval_output_drafts'::regclass,'tw_identity.approval_output_reservations'::regclass) and relkind='r' and relrowsecurity)<>2 then raise exception 'D2 output staging RLS missing';end if;
 if (select count(*) from pg_constraint where conrelid='tw_identity.approval_output_drafts'::regclass and convalidated)<>6 or (select count(*) from pg_constraint where conrelid='tw_identity.approval_output_reservations'::regclass and convalidated)<>13 then raise exception 'D2 output staging constraints invalid';end if;
 if not exists(select 1 from pg_index where indexrelid='tw_identity.output_reservations_destination'::regclass and indrelid='tw_identity.approval_output_reservations'::regclass and indisvalid and indisready and pg_get_expr(indpred,indrelid)='(released_at IS NULL)') then raise exception 'D2 output staging capacity index invalid';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('destination_charged_bytes','output_case_context','create_output_draft','output_draft_context','reserve_output_attachment','output_transfer_context','claim_output_attachment','record_output_stored','commit_verified_output','cancel_unclaimed_output','reserve_attachment','attachment_transfer_context','service_file_control'))<>13 or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('destination_charged_bytes','output_case_context','create_output_draft','output_draft_context','reserve_output_attachment','output_transfer_context','claim_output_attachment','record_output_stored','commit_verified_output','cancel_unclaimed_output')) then raise exception 'D2 output staging function inventory invalid';end if;
 for f in select p.oid,p.proname,p.prosecdef from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and p.proname in ('destination_charged_bytes','output_case_context','create_output_draft','output_draft_context','reserve_output_attachment','output_transfer_context','claim_output_attachment','record_output_stored','commit_verified_output','cancel_unclaimed_output','reserve_attachment','attachment_transfer_context','service_file_control') loop
  if not f.prosecdef or has_function_privilege('anon',f.oid,'EXECUTE') or has_function_privilege('authenticated',f.oid,'EXECUTE') or has_function_privilege('tw_attachment_service',f.oid,'EXECUTE')<>(f.proname='service_file_control') or has_function_privilege('tw_attachment_cleanup',f.oid,'EXECUTE') then raise exception 'D2 output staging function boundary failed: %',f.proname;end if;
  if exists(select 1 from pg_roles where rolname='service_role') then
   if has_function_privilege('service_role',f.oid,'EXECUTE') then raise exception 'D2 output staging service_role boundary failed: %',f.proname;end if;
  end if;
 end loop;
 foreach r in array array['anon','authenticated','service_role','tw_attachment_service','tw_attachment_cleanup'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   if has_any_column_privilege(r,'tw_identity.approval_output_drafts','SELECT,INSERT,UPDATE,REFERENCES') or has_any_column_privilege(r,'tw_identity.approval_output_reservations','SELECT,INSERT,UPDATE,REFERENCES') then raise exception 'D2 output staging column access exposed: %',r;end if;
   if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='tw_identity' and c.relkind in ('r','p','v','m','f') and ((not c.relrowsecurity and c.relkind in ('r','p')) or has_table_privilege(r,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))) then raise exception 'D2 output staging relation boundary failed: %',r;end if;
  end if;
 end loop;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace cross join (values ('tw_attachment_service'),('tw_attachment_cleanup')) a(name) where n.nspname='auth' and c.relkind in ('r','p','v','m','f') and has_table_privilege(a.name,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')) then raise exception 'D2 output staging auth relation boundary failed';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_service',p.oid,'EXECUTE')) is distinct from array['attachment_bind_runtime','attachment_runtime_preflight','commit_verified_attachment','record_attachment_stored','service_attachment_read_target','service_claim_attachment','service_file_command','service_file_control','service_file_create','service_file_form','service_open_file_intake','service_reserve_attachment'] then raise exception 'D2 output staging service allowlist invalid';end if;
 if (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='tw_identity' and has_function_privilege('tw_attachment_cleanup',p.oid,'EXECUTE')) is distinct from array['bound_storage_cleanup_target','finish_bound_storage_cleanup'] then raise exception 'D2 output staging worker allowlist invalid';end if;
 if (select count(*) from tw_identity.data_intake_gate)<>1 or not exists(select 1 from tw_identity.data_intake_gate where singleton and not enabled and not processing_enabled and not attachment_planning_enabled and not attachment_reservations_enabled and not attachment_transfers_enabled and not attachment_cleanup_enabled and not attachment_downloads_enabled and not file_lifecycle_enabled and not byos_enabled and not byos_cleanup_worker_enabled and not managed_cleanup_worker_enabled and not approval_output_enabled) then raise exception 'D2 output staging changed disabled gates';end if;
 if exists(select 1 from tw_identity.approval_output_drafts) or exists(select 1 from tw_identity.approval_output_reservations) then raise exception 'D2 output staging tables must start empty';end if;
 if tw_identity.destination_charged_bytes(null::uuid) is distinct from 0::numeric then raise exception 'D2 output staging empty charge invalid';end if;
 begin
  perform tw_identity.reserve_output_attachment(null::uuid,1,null::uuid,null::uuid,0,null::text,null::text);
  raise exception 'D2 output staging invalid reservation accepted';
 exception when invalid_parameter_value then null;
 end;
end $guard$;
commit;
