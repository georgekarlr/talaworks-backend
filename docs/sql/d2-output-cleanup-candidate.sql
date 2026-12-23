-- Disposable review after d2-output-replacement. No deployment or operational grants.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';
lock table tw_identity.data_intake_gate,tw_identity.storage_removal_jobs_v3,
 tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2,
 tw_identity.approval_output_reservations in share row exclusive mode;

-- Absence of a dispatch is usable only under the canonical history guards.
create function tw_identity.output_history_guarded_v4()
returns boolean language sql stable security invoker set search_path='' as $$
 select current_setting('session_replication_role')='origin' and count(*)=5
 from pg_trigger t join (values
  ('tw_identity.storage_dispatch_v2'::regclass,'storage_guard_dispatch_v2',23,'tw_identity.storage_guard_dispatch_v2()'::regprocedure),
  ('tw_identity.storage_dispatch_v2','storage_dispatch_no_delete_v2',11,'tw_identity.storage_deny_history_change_v2()'),
  ('tw_identity.storage_dispatch_v2','storage_history_no_truncate_2_v2',34,'tw_identity.storage_deny_history_change_v2()'),
  ('tw_identity.storage_attempts_v2','storage_guard_attempt_v2',23,'tw_identity.storage_guard_attempt_v2()'),
  ('tw_identity.approval_output_reservations','storage_retain_output_charge_v2',27,'tw_identity.storage_retain_attempt_charge_v2()')
 ) required(rel,name,kind,fn)
 on t.tgrelid=required.rel and t.tgname=required.name and t.tgtype=required.kind and t.tgfoid=required.fn
 where t.tgenabled='O' and t.tgqual is null
$$;

do $guard$
begin
 if current_user<>'postgres' or session_user<>'postgres'
 or not exists(select from tw_identity.data_intake_gate where singleton and not staff_output_transfers_enabled
   and not staff_output_cleanup_worker_enabled)
 or tw_identity.output_history_guarded_v4() is distinct from true
 or exists(select from tw_identity.approval_output_reservations r join tw_identity.storage_attempts_v2 a
   on a.output_reservation_id=r.id where r.replaces_id is not null and a.phase='reserved')
 or not exists(select from pg_trigger where tgrelid='tw_identity.storage_removal_jobs_v3'::regclass
   and tgname='removal_history_v3' and tgenabled='O')
 or exists(select from tw_identity.storage_removal_jobs_v3 where state in ('requested','approved','spent'))
 or not exists(select from pg_trigger where tgrelid='tw_identity.approval_output_reservations'::regclass
  and tgname='output_replacement_transition' and tgenabled='O')
 then raise exception 'Inactive output cleanup review required';end if;
end $guard$;

-- Reuse the metered job, independent approval window, immutable history
-- and one-use dispatch. Exactly one reservation family owns each job.
alter table tw_identity.storage_removal_jobs_v3
 alter column reservation_id drop not null,
 add column output_reservation_id uuid unique references tw_identity.approval_output_reservations(id),
 add constraint removal_family_v4 check(num_nonnulls(reservation_id,output_reservation_id)=1);
create function tw_identity.freeze_output_target_v4() returns trigger
language plpgsql set search_path='' as $$
begin
 if new.output_reservation_id is distinct from old.output_reservation_id
 then raise exception 'Removal target immutable' using errcode='40001';end if;
 return new;
end $$;
create trigger freeze_output_target_v4 before update on tw_identity.storage_removal_jobs_v3
 for each row execute function tw_identity.freeze_output_target_v4();

-- A finished multipart upload is one version. The unique sequence and
-- part indexes make exact counts plus these per-row checks gap-free.
create function tw_identity.output_dispatch_complete_v4(a tw_identity.storage_attempts_v2)
returns boolean language sql stable security invoker set search_path='' as $$
 select coalesce(a.output_reservation_id is not null and a.generation is not null
  and not exists(select from tw_identity.multipart_upload_sessions m
   where m.output_reservation_id=a.output_reservation_id or m.object_id=a.object_id)
  and count(*)=case a.transfer_kind when 'single' then 1 when 'multipart' then a.part_count+2 end
  and bool_and((x.state='acknowledged' and x.observed_at is not null and x.result_digest is not null
   and case a.transfer_kind
    when 'single' then x.sequence=1 and x.action='put'
    when 'multipart' then a.provider_session=a.generation and case x.action
     when 'start' then x.sequence=1
     when 'part' then x.part_number between 1 and a.part_count and x.sequence=x.part_number+1
      and x.part_length=least(a.part_bytes,a.expected_bytes-(x.part_number-1)::bigint*a.part_bytes)
      and x.part_sha1 is not null and x.part_sha256 is not null
     when 'finish' then x.sequence=a.part_count+2
     else false end
    else false end) is true),false)
 from tw_identity.storage_dispatch_v2 x where x.attempt_id=a.attempt_id
$$;

create function tw_identity.output_cleanup_source_v4(p_res uuid)
returns tw_identity.storage_attempts_v2 language sql stable set search_path='' as $$
 select a from tw_identity.approval_output_reservations r
 join tw_identity.approval_output_drafts d on d.id=r.draft_id
 join tw_identity.data_submissions s on s.id=d.submission_id and s.revision=d.case_revision
 join tw_identity.data_case_workflow w on w.submission_id=s.id and w.state='in_review' and w.decision is null
 join tw_identity.groups g on g.org_id=s.org_id and g.id=s.group_id and g.status='active'
 join tw_identity.attachment_destinations dst on dst.id=r.destination_id and dst.org_id=s.org_id and dst.group_id=s.group_id
 join tw_identity.storage_attempts_v2 a on a.attempt_id=r.attempt_id and a.output_reservation_id=r.id
 where r.id=p_res and r.released_at is null and r.committed_at is not null and r.attachment_id is not null
 and s.status='submitted' and s.applicant_id<>d.author_id and a.actor_id=d.author_id
 and a.applicant_reservation_id is null and a.output_draft_id=d.id and a.submission_id=s.id
 and a.case_revision=d.case_revision and a.draft_revision=r.claim_revision and d.revision>a.draft_revision
 and a.phase='stored' and a.published_at is not null and tw_identity.output_dispatch_complete_v4(a)
 and a.cleaned_at is null and a.recovery_frozen_at is null and a.generation is not null
 and (a.slot_id,a.object_id,a.destination_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   =(r.slot_id,r.object_id,r.destination_id,r.generation,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
 and a.publication_receipt=jsonb_build_object('attachmentId',r.attachment_id,'submissionId',s.id,'draftId',d.id,
   'slotId',r.slot_id,'revision',a.draft_revision+1,'mime',r.expected_mime,'bytes',r.expected_bytes)
 and tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint)
 and not exists(select from tw_identity.approval_output_releases where draft_id=d.id)
$$;

-- The publisher writes its receipt after the reservation update. Check it
-- at transaction end so a direct commit cannot retire the original first.
create function tw_identity.check_multipart_replacement_v4()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select from tw_identity.multipart_upload_sessions m
     where m.output_reservation_id=new.id or m.object_id=new.object_id)
 or (exists(select from tw_identity.storage_attempts_v2 a where a.transfer_kind='multipart'
     and (a.output_reservation_id=new.id or a.object_id=new.object_id or a.attempt_id=new.attempt_id))
   and not exists(select from tw_identity.output_cleanup_source_v4(new.id) src
      where src.attempt_id=new.attempt_id and src.transfer_kind='multipart'))
 then raise exception 'Multipart replacement publication unavailable' using errcode='40001';end if;
 return null;
end $$;
create constraint trigger multipart_replacement_publication_v4
 after update on tw_identity.approval_output_reservations deferrable initially deferred
 for each row when (new.replaces_id is not null and old.committed_at is null and new.committed_at is not null)
 execute function tw_identity.check_multipart_replacement_v4();

create function tw_identity.output_cleanup_owner_v4(p_org uuid,p_applicant uuid,p_author uuid)
returns uuid language sql stable set search_path='' as $$
 select o.owner_id from tw_identity.organizations o join tw_identity.memberships m
 on m.org_id=o.id and m.principal_id=o.owner_id and m.status='active'
 where o.id=p_org and o.status='active' and o.owner_id<>p_applicant and o.owner_id<>p_author
$$;

-- Keep the original replacement admission and claim checks. The current
-- ledger path additionally requires a distinct owner and a verifiable source.
create or replace function tw_identity.lock_output_original(
 p_draft uuid,p_slot uuid,p_destination uuid,p_original uuid
) returns void language plpgsql security definer set search_path='' as $$
declare original_object uuid;
begin
 perform 1 from tw_identity.data_intake_gate
 where singleton and attachment_cleanup_enabled and staff_output_cleanup_worker_enabled
 and staff_output_transfers_enabled and staff_output_pages_enabled for share;
 if not found then raise exception 'Output replacement unavailable' using errcode='42501';end if;
 select object_id into original_object from tw_identity.approval_output_reservations
 where id=p_original and draft_id=p_draft and slot_id=p_slot and destination_id=p_destination
 and released_at is null and cleanup_key is null and committed_at is not null
 and attachment_id is not null and attempt_id is not null and generation is not null for update;
 if not found then raise exception 'Output original unavailable' using errcode='40001';end if;
 if exists(select from tw_identity.multipart_upload_sessions where output_reservation_id=p_original or object_id=original_object)
 then raise exception 'Output cleanup path unavailable' using errcode='42501';end if;
 if exists(select from tw_identity.storage_attempts_v2 where output_reservation_id=p_original or object_id=original_object)
 and ((tw_identity.output_cleanup_source_v4(p_original)).attempt_id is null or not exists(
   select from tw_identity.approval_output_drafts d join tw_identity.data_submissions s on s.id=d.submission_id
   where d.id=p_draft and tw_identity.output_cleanup_owner_v4(s.org_id,s.applicant_id,d.author_id) is not null))
 then raise exception 'Output cleanup path unavailable' using errcode='42501';end if;
end $$;

-- Shared lock order for request, approval, dispatch and finalization.
-- The reservation must already have been retired by an authorized command.
create function tw_identity.lock_output_cleanup_v4(p_res uuid,p_revision integer)
returns tw_identity.storage_attempts_v2 language plpgsql set search_path='' as $$
declare r tw_identity.approval_output_reservations%rowtype;d tw_identity.approval_output_drafts%rowtype;
 a tw_identity.storage_attempts_v2%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict r from tw_identity.approval_output_reservations where id=p_res;
 d:=tw_identity.lock_output_draft(r.draft_id);
 select * into strict r from tw_identity.approval_output_reservations where id=p_res for update;
 if r.cleanup_key is null or r.cleanup_requested_at is null or d.revision is distinct from p_revision
 then raise exception 'Retired output revision required' using errcode='40001';end if;
 perform 1 from tw_identity.attachment_destinations where id=r.destination_id for update;
 perform 1 from tw_identity.storage_attempts_v2 where attempt_id=r.attempt_id for update;
 a:=tw_identity.output_cleanup_source_v4(p_res);
 if a.attempt_id is null then raise exception 'Output removal target unavailable' using errcode='40001';end if;
 return a;
end $$;

create function tw_identity.request_output_cleanup_v4(p_submission uuid,p_res uuid,p_revision integer,p_confirm boolean)
returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid:=tw_identity.actor();a tw_identity.storage_attempts_v2%rowtype;
 s tw_identity.data_submissions%rowtype;k uuid;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or actor is null or p_confirm is distinct from true or not exists(
  select from tw_identity.approval_output_reservations r join tw_identity.approval_output_drafts d on d.id=r.draft_id
  where r.id=p_res and d.author_id=actor and d.submission_id=p_submission)
 then raise exception 'Author confirmation required' using errcode='42501';end if;
 a:=tw_identity.lock_output_cleanup_v4(p_res,p_revision);
 select * into strict s from tw_identity.data_submissions where id=a.submission_id;
 perform tw_identity.group_directory_lock(s.org_id,actor);
 if a.actor_id<>actor or s.id<>p_submission or
 coalesce(tw_identity.data_staff_role(s.org_id,s.group_id,actor),'') not in ('Manager','Approver','Processor','Owner')
 or tw_identity.output_cleanup_owner_v4(s.org_id,s.applicant_id,actor) is null
 then raise exception 'Output author unavailable' using errcode='42501';end if;
 select cleanup_key into strict k from tw_identity.approval_output_reservations where id=p_res;
 insert into tw_identity.storage_removal_jobs_v3(job_id,attempt_id,output_reservation_id,org_id,requester_id,request_revision)
 values(k,a.attempt_id,p_res,s.org_id,actor,p_revision);
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(actor,s.org_id,'output_removal_requested',s.id);
 return k;
end $$;

create function tw_identity.lock_output_job_v4(p_job uuid,p_state text)
returns tw_identity.storage_attempts_v2 language plpgsql set search_path='' as $$
declare j tw_identity.storage_removal_jobs_v3%rowtype;a tw_identity.storage_attempts_v2%rowtype;
 s tw_identity.data_submissions%rowtype;
begin
 select * into strict j from tw_identity.storage_removal_jobs_v3 where job_id=p_job and output_reservation_id is not null;
 a:=tw_identity.lock_output_cleanup_v4(j.output_reservation_id,j.request_revision);
 select * into strict j from tw_identity.storage_removal_jobs_v3 where job_id=p_job for update;
 select * into strict s from tw_identity.data_submissions where id=a.submission_id;
 if j.state is distinct from p_state or j.attempt_id<>a.attempt_id or s.org_id<>j.org_id or j.requester_id<>a.actor_id
 or not exists(select from tw_identity.approval_output_reservations where id=j.output_reservation_id and cleanup_key=j.job_id)
 then raise exception 'Output job conflict' using errcode='40001';end if;
 return a;
end $$;

-- All authorizations use the same membership, role and gate checks.
-- After dispatch, evidence remains recordable even if a role is revoked.
create function tw_identity.active_output_owner_v4(a tw_identity.storage_attempts_v2)
returns uuid language plpgsql set search_path='' as $$
declare s tw_identity.data_submissions%rowtype;owner_id uuid;
begin
 select * into strict s from tw_identity.data_submissions where id=a.submission_id;
 owner_id:=tw_identity.output_cleanup_owner_v4(s.org_id,s.applicant_id,a.actor_id);
 perform 1 from tw_identity.memberships m where m.org_id=s.org_id and m.principal_id=owner_id
   and m.status='active' for share;
 if not found then raise exception 'Independent owner authorization required' using errcode='42501';end if;
 perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled
   and staff_output_cleanup_worker_enabled for share;
 if not found or owner_id is null
  or coalesce(tw_identity.data_staff_role(s.org_id,s.group_id,a.actor_id),'') not in ('Manager','Approver','Processor','Owner')
 then raise exception 'Independent owner authorization required' using errcode='42501';end if;
 return owner_id;
end $$;

create function tw_identity.authorized_output_job_v4(p_job uuid,p_state text)
returns tw_identity.storage_attempts_v2 language plpgsql set search_path='' as $$
declare a tw_identity.storage_attempts_v2%rowtype;owner_id uuid;
begin
 a:=tw_identity.lock_output_job_v4(p_job,p_state);
 if p_state in ('requested','approved') then
  owner_id:=tw_identity.active_output_owner_v4(a);
  if (p_state='requested' and owner_id is distinct from tw_identity.actor())
   or (p_state='approved' and not exists(select from tw_identity.storage_removal_jobs_v3
       where job_id=p_job and approved_by=owner_id and approval_expires_at>clock_timestamp()))
  then raise exception 'Independent owner authorization required' using errcode='42501';end if;
 end if;
 return a;
end $$;

create function tw_identity.approve_output_cleanup_v4(p_job uuid,p_confirm boolean)
returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid:=tw_identity.actor();stamp timestamptz;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or actor is null or p_confirm is distinct from true then raise exception 'Approval required' using errcode='42501';end if;
 perform tw_identity.authorized_output_job_v4(p_job,'requested');
 stamp:=clock_timestamp();
 update tw_identity.storage_removal_jobs_v3 set state='approved',approved_by=actor,approved_at=stamp,
  approval_expires_at=stamp+interval '5 minutes' where job_id=p_job and state='requested';
 if not found then raise exception 'Output approval conflict' using errcode='40001';end if;
 return p_job;
end $$;

create function tw_identity.spend_output_cleanup_v4(p_job uuid,p_writer_ref text)
returns jsonb language plpgsql set search_path='' as $$
declare a tw_identity.storage_attempts_v2%rowtype;dispatch uuid:=gen_random_uuid();expiry timestamptz;
begin
 if session_user<>'postgres' or current_user<>'postgres' or p_writer_ref is null or p_writer_ref!~'^[A-Za-z0-9._:-]{1,160}$'
 then raise exception 'Removal administrator required' using errcode='42501';end if;
 a:=tw_identity.authorized_output_job_v4(p_job,'approved');
 update tw_identity.storage_removal_jobs_v3 set state='spent',dispatch_id=dispatch,
  writer_assurance_ref=p_writer_ref,spent_at=clock_timestamp()
 where job_id=p_job and state='approved' and approval_expires_at>clock_timestamp()
 returning approval_expires_at into expiry;
 if not found then raise exception 'Output dispatch conflict' using errcode='40001';end if;
 return jsonb_build_object('jobId',p_job,'dispatchId',dispatch,'attemptId',a.attempt_id,'destinationId',a.destination_id,
  'fingerprint',a.fingerprint,'mode',a.mode,'objectId',a.object_id,'generation',a.generation,
  'bytes',a.expected_bytes,'expiresAt',floor(extract(epoch from expiry)*1000)::bigint);
end $$;

-- Both retention guards require the same observed job and generation.
create function tw_identity.output_cleanup_observed_v4(p_attempt uuid,p_stamp timestamptz)
returns boolean language sql volatile set search_path='' as $$
 select session_user='postgres' and current_user='postgres' and exists(
  select from tw_identity.storage_attempts_v2 a
  join tw_identity.storage_removal_jobs_v3 j on j.attempt_id=a.attempt_id and j.output_reservation_id=a.output_reservation_id
  join tw_identity.approval_output_reservations r on r.id=a.output_reservation_id and r.attempt_id=a.attempt_id
  join tw_identity.approval_output_drafts d on d.id=r.draft_id and d.id=a.output_draft_id and d.revision=j.request_revision
  join tw_identity.data_submissions s on s.id=d.submission_id and s.id=a.submission_id and s.org_id=j.org_id
  where a.attempt_id=p_attempt and j.state='observed' and j.observed_at=p_stamp and j.job_id=r.cleanup_key
   and j.requester_id=a.actor_id and j.approved_by<>j.requester_id and tw_identity.output_dispatch_complete_v4(a)
   and r.cleanup_requested_at is not null and r.released_at is null and r.committed_at is not null
   and a.generation=r.generation and a.destination_id=r.destination_id and a.object_id=r.object_id
   and a.phase='stored' and a.published_at is not null and a.publication_receipt->>'attachmentId'=r.attachment_id::text
   and not exists(select from tw_identity.approval_output_releases where draft_id=d.id)
   and j.observation_digest=tw_identity.removal_observation_digest_v3(j.job_id,j.dispatch_id,a.attempt_id,
     a.destination_id,a.fingerprint,a.object_id,a.generation,a.expected_bytes))
$$;

-- A canonical claim reserves space before the first storage dispatch.
-- Keep a separate immutable receipt for that exact transition. Never
-- synthesize a generation or an observation of remote deletion.
create table tw_identity.output_unused_claims_v4(
 attempt_id uuid primary key references tw_identity.storage_attempts_v2(attempt_id),
 reservation_id uuid not null unique references tw_identity.approval_output_reservations(id),
 cancelled_at timestamptz not null
);
alter table tw_identity.output_unused_claims_v4 enable row level security;
revoke all on tw_identity.output_unused_claims_v4 from public,anon,authenticated,service_role,
 authenticator,tw_attachment_service,tw_attachment_cleanup;
create trigger unused_claim_immutable_v4 before update or delete on tw_identity.output_unused_claims_v4
 for each row execute function tw_identity.storage_deny_history_change_v2();
create trigger unused_claim_no_truncate_v4 before truncate on tw_identity.output_unused_claims_v4
 for each statement execute function tw_identity.storage_deny_history_change_v2();

alter table tw_identity.storage_attempts_v2 drop constraint storage_cleaned_v2,
 add constraint storage_cleaned_v2 check(cleaned_at is null or
  (recovery_frozen_at is not null and (
    (phase='stored' and cleaned_at>=recovery_frozen_at)
    or (phase='reserved' and output_reservation_id is not null and provider_session is null
     and generation is null and published_at is null and cleaned_at=recovery_frozen_at))));
alter table tw_identity.approval_output_reservations drop constraint output_cleanup_state,
 add constraint output_cleanup_state check(
  (cleanup_key is null)=(cleanup_requested_at is null) and
  (cleanup_key is null or attempt_id is not null) and
  (released_at is null or attempt_id is null or (cleanup_key is not null and generation is not null)
   or (replaces_id is not null and generation is null and cleanup_key is null and committed_at is null)));

-- Both retention triggers require the same receipt and zero dispatch rows.
create function tw_identity.output_unused_claim_v4(p_attempt uuid,p_stamp timestamptz)
returns boolean language sql volatile security invoker set search_path='' as $$
 select session_user='authenticator' and current_setting('role',true)='authenticated' and exists(
  select from tw_identity.output_unused_claims_v4 c
  join tw_identity.storage_attempts_v2 a on a.attempt_id=c.attempt_id and a.output_reservation_id=c.reservation_id
  join tw_identity.approval_output_reservations r on r.id=c.reservation_id and r.attempt_id=a.attempt_id
  join tw_identity.approval_output_drafts d on d.id=r.draft_id and d.id=a.output_draft_id
  where c.attempt_id=p_attempt and c.cancelled_at=p_stamp and a.phase='reserved'
   and a.actor_id=tw_identity.actor() and d.author_id=a.actor_id and d.revision=a.draft_revision
   and r.replaces_revision=d.revision and r.replaces_id is not null and r.object_id=a.object_id
   and r.cleanup_key is null and r.committed_at is null and r.released_at is null and r.generation is null
   and a.provider_session is null and a.generation is null and a.published_at is null
   and not exists(select from tw_identity.storage_dispatch_v2 x where x.attempt_id=a.attempt_id)
   and not exists(select from tw_identity.multipart_upload_sessions m
     where m.output_reservation_id=r.id or m.object_id=r.object_id))
$$;

create function tw_identity.cancel_unused_replacement_v4(
 p_submission uuid,p_draft uuid,p_res uuid,p_revision integer,p_confirm boolean
) returns jsonb language plpgsql security definer set search_path='' as $$
declare d tw_identity.approval_output_drafts%rowtype; r tw_identity.approval_output_reservations%rowtype;
 a tw_identity.storage_attempts_v2%rowtype; stamp timestamptz; receipt jsonb;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
  or p_confirm is distinct from true or tw_identity.actor() is null or p_revision is null
  or p_revision not between 1 and 2147483646
 then raise exception 'Author confirmation required' using errcode='42501';end if;
 perform tw_identity.storage_lock_budget_v2();
 perform 1 from tw_identity.data_intake_gate where singleton and attachment_cleanup_enabled
  and staff_output_cleanup_worker_enabled and staff_output_transfers_enabled and staff_output_pages_enabled for share;
 if not found then raise exception 'Cancellation unavailable' using errcode='42501';end if;
 select * into d from tw_identity.approval_output_drafts where id=p_draft and submission_id=p_submission
  and author_id=tw_identity.actor();
 if not found then raise exception 'Access denied' using errcode='42501';end if;
 perform tw_identity.output_case_context(d.submission_id,d.case_revision);
 select * into strict d from tw_identity.approval_output_drafts where id=p_draft for update;
 if d.author_id is distinct from tw_identity.actor() or d.submission_id is distinct from p_submission
  or exists(select from tw_identity.approval_output_releases where draft_id=d.id)
 then raise exception 'Access denied' using errcode='42501';end if;
 select * into r from tw_identity.approval_output_reservations where id=p_res and draft_id=d.id
  and replaces_id is not null and replaces_revision=p_revision and claim_revision=p_revision
  and attempt_id is not null and cleanup_key is null and committed_at is null and generation is null for update;
 if not found then raise exception 'Unused replacement required' using errcode='40001';end if;
 receipt:=jsonb_build_object('reservationId',r.id,'revision',p_revision+1);
 if r.released_at is not null then
  if exists(select from tw_identity.output_unused_claims_v4 c join tw_identity.storage_attempts_v2 x
   on x.attempt_id=c.attempt_id and x.output_reservation_id=c.reservation_id and x.cleaned_at=c.cancelled_at
   where c.attempt_id=r.attempt_id and c.reservation_id=r.id and c.cancelled_at=r.released_at
   and x.actor_id=d.author_id) then return receipt;end if;
  raise exception 'Unused replacement required' using errcode='40001';
 end if;
 if d.revision<>p_revision then raise exception 'Output revision conflict' using errcode='40001';end if;
 if tw_identity.output_history_guarded_v4() is distinct from true
 then raise exception 'Storage history unavailable' using errcode='40001';end if;
 perform tw_identity.lock_output_original(d.id,r.slot_id,r.destination_id,r.replaces_id);
 perform 1 from tw_identity.attachment_destinations where id=r.destination_id for update;
 select * into a from tw_identity.storage_attempts_v2 where attempt_id=r.attempt_id
  and output_reservation_id=r.id and output_draft_id=d.id and submission_id=d.submission_id
  and actor_id=d.author_id and case_revision=d.case_revision and draft_revision=d.revision
  and (object_id,destination_id,slot_id,expected_bytes,expected_sha256,expected_mime,expires_at)
    =(r.object_id,r.destination_id,r.slot_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
  and phase='reserved' and generation is null and provider_session is null and published_at is null
  and recovery_frozen_at is null and cleaned_at is null for update;
 if not found or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
  or exists(select from tw_identity.storage_dispatch_v2 where attempt_id=r.attempt_id)
  or exists(select from tw_identity.multipart_upload_sessions where output_reservation_id=r.id or object_id=r.object_id)
 then raise exception 'Unused replacement required' using errcode='40001';end if;
 stamp:=clock_timestamp();
 insert into tw_identity.output_unused_claims_v4(attempt_id,reservation_id,cancelled_at) values(a.attempt_id,r.id,stamp);
 if not found then raise exception 'Cancellation conflict' using errcode='40001';end if;
 update tw_identity.storage_attempts_v2 set cleaned_at=stamp,recovery_frozen_at=stamp where attempt_id=a.attempt_id;
 if not found then raise exception 'Cancellation conflict' using errcode='40001';end if;
 update tw_identity.approval_output_reservations set released_at=stamp where id=r.id;
 if not found then raise exception 'Cancellation conflict' using errcode='40001';end if;
 update tw_identity.approval_output_drafts set revision=revision+1 where id=d.id;
 if not found then raise exception 'Cancellation conflict' using errcode='40001';end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id)
  select d.author_id,s.org_id,'output_replacement_cancelled',s.id from tw_identity.data_submissions s where s.id=d.submission_id;
 if not found then raise exception 'Cancellation conflict' using errcode='40001';end if;
 return receipt;
end $$;

-- Preserve the existing applicant predicate and the private function ACL.
CREATE OR REPLACE FUNCTION tw_identity.removal_attempt_finalization_allowed_v3(p_old tw_identity.storage_attempts_v2,p_new tw_identity.storage_attempts_v2)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $f$
 SELECT coalesce(
 current_user='postgres' AND p_old.recovery_frozen_at IS NULL AND p_old.cleaned_at IS NULL
 AND p_new.cleaned_at IS NOT NULL AND p_new.recovery_frozen_at=p_new.cleaned_at
 AND (to_jsonb(p_new)-ARRAY['recovery_frozen_at','cleaned_at','reservation_kind','reservation_key'])
 IS NOT DISTINCT FROM (to_jsonb(p_old)-ARRAY['recovery_frozen_at','cleaned_at','reservation_kind','reservation_key'])
 AND ((p_old.phase='reserved' AND p_old.output_reservation_id IS NOT NULL
       AND tw_identity.output_unused_claim_v4(p_old.attempt_id,p_new.cleaned_at))
 OR (session_user='postgres' AND p_old.phase='stored' AND p_old.published_at IS NOT NULL
 AND ((p_old.applicant_reservation_id IS NOT NULL AND EXISTS(SELECT 1 FROM tw_identity.storage_removal_jobs_v3 j JOIN tw_identity.attachment_reservations r ON r.id=j.reservation_id
  WHERE j.attempt_id=p_old.attempt_id AND j.reservation_id=p_old.applicant_reservation_id AND j.state='observed'
  AND j.observed_at=p_new.cleaned_at AND j.observation_digest=tw_identity.removal_observation_digest_v3(j.job_id,j.dispatch_id,p_old.attempt_id,p_old.destination_id,p_old.fingerprint,p_old.object_id,p_old.generation,p_old.expected_bytes)
  AND r.org_id=j.org_id AND r.cleanup_key=j.job_id AND r.cleanup_requested_at IS NOT NULL AND r.released_at IS NULL
  AND r.object_id=p_old.object_id AND r.destination_id=p_old.destination_id AND r.submission_id=p_old.submission_id))
  OR (p_old.output_reservation_id IS NOT NULL AND tw_identity.output_cleanup_observed_v4(p_old.attempt_id,p_new.cleaned_at))))),false)
$f$;
CREATE OR REPLACE FUNCTION tw_identity.storage_retain_attempt_charge_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF tg_op='UPDATE' THEN
  IF new.released_at IS NOT DISTINCT FROM old.released_at THEN RETURN new;END IF;
 END IF;
 IF tg_table_schema<>'tw_identity' OR tg_table_name NOT IN ('attachment_reservations','approval_output_reservations') THEN RAISE EXCEPTION 'Unexpected retention trigger';END IF;
 -- Only the exact atomic finalization can release a previously attempted
 -- applicant file. Preserve the historic reservation/attempt/receipt rows.
 IF tg_op='UPDATE' AND tg_table_name='attachment_reservations'
 AND old.released_at IS NULL AND new.released_at IS NOT NULL
 THEN
  IF tw_identity.removal_reservation_finalization_allowed_v3(old.id,to_jsonb(old),to_jsonb(new)) THEN RETURN new;END IF;
 END IF;
 IF tg_op='UPDATE' AND tg_table_name='approval_output_reservations'
 AND old.released_at IS NULL AND new.released_at IS NOT NULL THEN
  IF (to_jsonb(new)-'released_at') IS NOT DISTINCT FROM (to_jsonb(old)-'released_at')
  AND (tw_identity.output_cleanup_observed_v4(old.attempt_id,new.released_at)
    OR tw_identity.output_unused_claim_v4(old.attempt_id,new.released_at))
  AND EXISTS(SELECT FROM tw_identity.storage_attempts_v2 a WHERE a.attempt_id=old.attempt_id
    AND a.output_reservation_id=old.id AND a.cleaned_at=new.released_at AND a.recovery_frozen_at=a.cleaned_at)
  THEN RETURN new;END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a WHERE (tg_table_name='attachment_reservations' AND a.applicant_reservation_id=old.id) OR (tg_table_name='approval_output_reservations' AND a.output_reservation_id=old.id) OR a.object_id=old.object_id)
 THEN RAISE EXCEPTION 'Attempted reservation capacity retained' USING errcode='40001';END IF;
 IF tg_op='DELETE' THEN RETURN old;END IF;RETURN new;
END $function$
;

-- The operator must use the existing exact-version adapter after a durable
-- spend. The digest correlates evidence. It cannot establish absence alone.
create function tw_identity.record_output_cleanup_v4(p_job uuid,p_dispatch uuid,p_digest text,p_observed boolean)
returns void language plpgsql set search_path='' as $$
declare j tw_identity.storage_removal_jobs_v3%rowtype;a tw_identity.storage_attempts_v2%rowtype;
 stamp timestamptz;
begin
 if current_user<>'postgres' or session_user<>'postgres' or p_dispatch is null or p_observed is null
 or (p_observed and (p_digest is null or p_digest!~'^[a-f0-9]{64}$')) or (not p_observed and p_digest is not null)
 then raise exception 'Invalid output observation' using errcode='42501';end if;
 perform tw_identity.storage_lock_budget_v2();
 select * into strict j from tw_identity.storage_removal_jobs_v3 where job_id=p_job and output_reservation_id is not null;
 if j.dispatch_id is distinct from p_dispatch then raise exception 'Output dispatch mismatch' using errcode='42501';end if;
 if j.state='unknown' and not p_observed then return;end if;
 if j.state='observed' and p_observed and j.observation_digest=p_digest and exists(
  select from tw_identity.storage_attempts_v2 t join tw_identity.approval_output_reservations r on r.id=t.output_reservation_id
  where t.attempt_id=j.attempt_id and r.id=j.output_reservation_id and r.cleanup_key=p_job and t.cleaned_at=j.observed_at
   and t.recovery_frozen_at=j.observed_at and r.released_at=j.observed_at)
 then return;end if;
 if j.state<>'spent' then raise exception 'Output observation conflict' using errcode='40001';end if;
 if not p_observed then
  update tw_identity.storage_removal_jobs_v3 set state='unknown' where job_id=p_job and state='spent' and dispatch_id=p_dispatch;
  if not found then raise exception 'Output observation conflict' using errcode='40001';end if;
  return;
 end if;
 a:=tw_identity.authorized_output_job_v4(p_job,'spent');
 if p_digest is distinct from tw_identity.removal_observation_digest_v3(p_job,p_dispatch,a.attempt_id,
   a.destination_id,a.fingerprint,a.object_id,a.generation,a.expected_bytes)
 then raise exception 'Output evidence mismatch' using errcode='40001';end if;
 stamp:=clock_timestamp();
 update tw_identity.storage_removal_jobs_v3 set state='observed',observed_at=stamp,observation_digest=p_digest
 where job_id=p_job and state='spent' and dispatch_id=p_dispatch;
 if not found then raise exception 'Output observation conflict' using errcode='40001';end if;
 update tw_identity.storage_attempts_v2 set recovery_frozen_at=stamp,cleaned_at=stamp
 where attempt_id=a.attempt_id and cleaned_at is null and recovery_frozen_at is null;
 if not found then raise exception 'Output attempt conflict' using errcode='40001';end if;
 update tw_identity.approval_output_reservations set released_at=stamp
 where id=j.output_reservation_id and cleanup_key=p_job and released_at is null;
 if not found then raise exception 'Output cleanup conflict' using errcode='40001';end if;
 update tw_identity.approval_output_drafts set revision=revision+1 where id=a.output_draft_id and revision=j.request_revision;
 if not found then raise exception 'Output revision conflict' using errcode='40001';end if;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(j.requester_id,j.org_id,'output_cleanup_completed',a.submission_id);
end $$;

revoke all on function tw_identity.output_history_guarded_v4(),tw_identity.cancel_unused_replacement_v4(uuid,uuid,uuid,integer,boolean),
 tw_identity.output_unused_claim_v4(uuid,timestamptz),tw_identity.output_dispatch_complete_v4(tw_identity.storage_attempts_v2),
 tw_identity.check_multipart_replacement_v4(),tw_identity.freeze_output_target_v4(),tw_identity.output_cleanup_source_v4(uuid),
 tw_identity.output_cleanup_owner_v4(uuid,uuid,uuid),tw_identity.lock_output_cleanup_v4(uuid,integer),
 tw_identity.lock_output_job_v4(uuid,text),tw_identity.active_output_owner_v4(tw_identity.storage_attempts_v2),
 tw_identity.request_output_cleanup_v4(uuid,uuid,integer,boolean),tw_identity.authorized_output_job_v4(uuid,text),
 tw_identity.approve_output_cleanup_v4(uuid,boolean),tw_identity.spend_output_cleanup_v4(uuid,text),
 tw_identity.output_cleanup_observed_v4(uuid,timestamptz),tw_identity.record_output_cleanup_v4(uuid,uuid,text,boolean)
 from public,anon,authenticated,service_role,authenticator,tw_attachment_service,tw_attachment_cleanup;
commit;
