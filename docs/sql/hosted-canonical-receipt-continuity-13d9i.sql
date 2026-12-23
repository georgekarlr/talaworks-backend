-- 13D9I: inert receipt and interrupted-operation continuity extension.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $interlock$ begin
 raise exception '13D9I draft: canonical migration, effective grants and production prerequisites required';
end $interlock$;

-- Do not advertise a frozen multipart attempt as dispatchable.
create or replace function tw_identity.storage_multipart_live_v2(p_actor uuid,p_session uuid,p_attempt uuid) returns tw_identity.storage_attempts_v2
language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype;
 t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype;
 d tw_identity.approval_output_drafts%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 perform tw_identity.require_multipart_ledger();
 if a.transfer_kind<>'multipart' or a.recovery_frozen_at is not null or a.cleaned_at is not null or a.published_at is not null or a.expires_at<=clock_timestamp()
 or p_actor is distinct from a.actor_id or p_session is distinct from a.session_id
 or tw_identity.actor() is distinct from a.actor_id
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from a.session_id::text
 or not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or tw_identity.runtime_destination_configured(a.destination_id) is distinct from true then
  raise exception 'Access denied' using errcode='42501';
 end if;
 if a.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(a.applicant_reservation_id,a.draft_revision);
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.applicant_id is distinct from a.actor_id or r.submission_id is distinct from a.submission_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state is distinct from (case when a.phase='stored' then 'stored' else 'claimed' end) or t.generation is distinct from a.generation then raise exception 'Claim conflict' using errcode='40001';end if;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(a.submission_id,a.output_draft_id);
  o:=tw_identity.output_transfer_context(a.output_draft_id,a.output_reservation_id,a.draft_revision);
  select * into strict d from tw_identity.approval_output_drafts where id=a.output_draft_id;
  if d.submission_id is distinct from a.submission_id or d.case_revision is distinct from a.case_revision
   or o.released_at is not null or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Claim conflict' using errcode='40001';end if;
 end if;
 return a;
end $f$;



-- Exact reservation lookup; absence only permits the ordinary first claim
-- path. It cannot authorize replay of a provider mutation. Global lock
-- serializes the lookup with other v2 transitions; claim/spend must still
-- recheck their own predicates in their own transactions.
create function tw_identity.storage_multipart_discover_v2(
 p_actor uuid,p_session uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer
) returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype; w jsonb;
begin
 perform tw_identity.storage_lock_budget_v2();
 perform tw_identity.require_multipart_ledger();
 -- Check current canonical context even when no attempt exists; a null
 -- response cannot act as an oracle for another user's reservation.
 if p_draft is null then
  if p_case_revision is distinct from p_revision then raise exception 'Scope denied' using errcode='42501';end if;
  if (tw_identity.attachment_transfer_context(p_res,p_revision)).submission_id is distinct from p_submission
  then raise exception 'Scope denied' using errcode='42501';end if;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(p_submission,p_draft);
  perform tw_identity.output_transfer_context(p_draft,p_res,p_revision);
  if not exists(select 1 from tw_identity.approval_output_drafts where id=p_draft and submission_id=p_submission
   and case_revision=p_case_revision) then raise exception 'Scope denied' using errcode='42501';end if;
 end if;
 select * into a from tw_identity.storage_attempts_v2 where
  (p_draft is null and applicant_reservation_id=p_res) or (p_draft is not null and output_reservation_id=p_res);
 if not found then return null;end if;
 w:=tw_identity.storage_multipart_work_v2(p_actor,p_session,a.attempt_id,p_submission,p_draft,p_res,p_case_revision,p_revision);
 -- Only the existing redacted progress contract. No provider generation,
 -- intent digests, private object ID or credentials in discovery response.
 return w->'progress';
end $f$;

-- Receipt replay is read-only and requires the original actor/session and
-- original request revision plus current editable canonical revision.
-- Never grant access based solely on a historical receipt. No readback,
-- new spend, claim, commit, quota release or provider I/O on a replay.
create function tw_identity.storage_receipt_v2(
 p_actor uuid,p_session uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,
 p_kind text,p_attempt uuid,p_bytes bigint,p_sha256 text
) returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype; d tw_identity.approval_output_drafts%rowtype;
 slot uuid; v jsonb; canonical_id uuid;
begin
 if p_actor is null or p_session is null or p_submission is null or p_res is null or p_revision is null
 or p_revision not between 1 and 2147483646 or p_kind is null or p_kind not in ('single','multipart')
 or tw_identity.actor() is distinct from p_actor
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from p_session::text
 or (p_kind='single' and (p_attempt is not null or p_bytes is null or p_bytes not between 1 and 10485760 or p_sha256 is null or p_sha256 !~ '^[0-9a-f]{64}$'))
 or (p_kind='multipart' and (p_attempt is null or p_bytes is not null or p_sha256 is not null or p_case_revision is null))
 or (p_draft is null and p_case_revision is distinct from p_revision)
 or (p_case_revision is not null and p_case_revision<1)
 then raise exception 'Receipt scope denied' using errcode='42501';end if;
 perform tw_identity.storage_lock_budget_v2();
 if p_kind='multipart' then
  perform tw_identity.require_multipart_ledger();
  perform 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled for share;
  if not found then raise exception 'Multipart receipt unavailable' using errcode='42501';end if;
 end if;
 select * into a from tw_identity.storage_attempts_v2 where
  (p_draft is null and applicant_reservation_id=p_res) or (p_draft is not null and output_reservation_id=p_res);
 if not found then
  -- Null only after current authorization of the exact original scope.
  if p_kind='multipart' then raise exception 'Receipt scope denied' using errcode='42501';end if;
  if p_draft is null then
   r:=tw_identity.attachment_transfer_context(p_res,p_revision);
   if r.submission_id is distinct from p_submission or r.applicant_id is distinct from p_actor
   or (r.expected_bytes,r.expected_sha256) is distinct from (p_bytes,p_sha256) then raise exception 'Receipt scope denied' using errcode='42501';end if;
  else
   perform tw_identity.require_staff_output_transfer();
   perform tw_identity.require_output_draft_scope(p_submission,p_draft);
   o:=tw_identity.output_transfer_context(p_draft,p_res,p_revision);
   if (o.expected_bytes,o.expected_sha256) is distinct from (p_bytes,p_sha256) then raise exception 'Receipt scope denied' using errcode='42501';end if;
   if p_case_revision is not null and not exists(select 1 from tw_identity.approval_output_drafts
    where id=p_draft and submission_id=p_submission and case_revision=p_case_revision) then raise exception 'Receipt scope denied' using errcode='42501';end if;
  end if;
  return null;
 end if;
 if a.actor_id is distinct from p_actor or a.session_id is distinct from p_session or a.submission_id is distinct from p_submission
 or a.output_draft_id is distinct from p_draft or a.draft_revision is distinct from p_revision or a.transfer_kind is distinct from p_kind
 or (p_case_revision is not null and coalesce(a.case_revision,a.draft_revision) is distinct from p_case_revision)
 or (p_kind='multipart' and a.attempt_id is distinct from p_attempt)
 or (p_kind='single' and (a.expected_bytes,a.expected_sha256) is distinct from (p_bytes,p_sha256))
 or a.recovery_frozen_at is not null or a.cleaned_at is not null or a.expires_at<=clock_timestamp()
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or tw_identity.runtime_destination_configured(a.destination_id) is distinct from true
 or not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 then raise exception 'Receipt scope denied' using errcode='42501';end if;
 if a.published_at is null then
  -- For single upload, an existing unpublished attempt is never a new
  -- claim opportunity. Multipart commit may proceed only via its existing
  -- live work and readback checks; this lookup grants no mutation.
  if p_kind='single' then raise exception 'Single transfer unresolved' using errcode='40001';end if;
  perform tw_identity.storage_multipart_live_v2(p_actor,p_session,a.attempt_id);
  return null;
 end if;
 if a.phase<>'stored' or a.generation is null or a.publication_receipt is null
 or (p_kind='multipart' and a.generation is distinct from a.provider_session)
 or exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and (state<>'acknowledged' or result_digest is null))
 or (select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id)<>case when p_kind='single' then 1 else a.part_count+2 end
 then raise exception 'Receipt inconsistent' using errcode='40001';end if;
 if p_draft is null then
  r:=tw_identity.attachment_transfer_context(p_res,p_revision+1);
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=p_res for update;
  if r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or r.released_at is not null or r.cleanup_requested_at is not null
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision or t.state<>'committed'
   or t.generation is distinct from a.generation or t.committed_at is null
   then raise exception 'Receipt inconsistent' using errcode='40001';end if;
  select id into strict canonical_id from tw_identity.committed_attachments where reservation_id=r.id and committed_at=t.committed_at;
  slot:=r.slot_id;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(p_submission,p_draft);
  o:=tw_identity.output_transfer_context(p_draft,p_res,p_revision+1);
  select * into strict d from tw_identity.approval_output_drafts where id=p_draft;
  if d.submission_id is distinct from a.submission_id or d.case_revision is distinct from a.case_revision
   or d.author_id is distinct from a.actor_id or o.released_at is not null or o.cleanup_requested_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is null or o.attachment_id is null
   then raise exception 'Receipt inconsistent' using errcode='40001';end if;
  canonical_id:=o.attachment_id;slot:=o.slot_id;
 end if;
 v:=jsonb_build_object('attachmentId',canonical_id,'submissionId',a.submission_id,'slotId',slot,
 'revision',a.draft_revision+1,'bytes',a.expected_bytes,'mime',a.expected_mime)
 ||case when p_draft is null then '{}'::jsonb else jsonb_build_object('draftId',p_draft) end;
 if v is distinct from a.publication_receipt or a.expires_at<=clock_timestamp()
 then raise exception 'Receipt inconsistent' using errcode='40001';end if;
 return v;
end $f$;

-- Same fixed transfer-machine and live actor/manifest boundary as claim.
create function tw_attachment_http_private.multipart_discover_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_discover_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
create function tw_attachment_http_private.receipt_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_kind text,p_attempt uuid,p_bytes bigint,p_sha256 text)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_receipt_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind,p_attempt,p_bytes,p_sha256);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
create function public.tw_attachment_http_v2_multipart_discover(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_discover_v2(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision) $f$;
create function public.tw_attachment_http_v2_receipt(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_kind text,p_attempt uuid,p_bytes bigint,p_sha256 text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.receipt_v2(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind,p_attempt,p_bytes,p_sha256) $f$;
revoke all on function tw_identity.storage_multipart_discover_v2(uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_receipt_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text),
 tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),
 tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text),
 public.tw_attachment_http_v2_multipart_discover(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),
 public.tw_attachment_http_v2_receipt(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)
 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- No new grants, owner assignment, automatic unknown reconciliation or
-- deletion/cleanup receipt replay. Future reviewed migration only.
rollback;
