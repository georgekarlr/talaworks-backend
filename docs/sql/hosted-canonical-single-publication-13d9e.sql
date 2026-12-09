-- 13D9E: inert single-transfer publication extension, after 13D9B/C/D.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $interlock$ begin
 raise exception '13D9E draft: requires reviewed role ownership, writer cutover, provider provenance and production prerequisites';
end $interlock$;
alter table tw_identity.storage_attempts_v2
 add column published_at timestamptz,
 add column publication_receipt jsonb,
 add constraint storage_publication_v2 check(
 (published_at is null and publication_receipt is null) or
 (published_at is not null and phase='stored' and generation is not null and publication_receipt is not null
 and jsonb_typeof(publication_receipt)='object' and published_at>=created_at));
-- Only acknowledged canonical publication removes an attempt from the
-- extra admission budget. Existing physical charge remains unchanged.
create or replace function tw_identity.storage_check_budget_v2(p_destination uuid,p_new_bytes bigint,p_new_count integer)
 returns void language plpgsql security invoker set search_path='' as $f$
declare g tw_identity.storage_attempt_budget_v2%rowtype;
 d tw_identity.storage_destination_budget_v2%rowtype;
 q bigint; n bigint; total numeric; dn bigint; dt numeric; charged numeric;
begin
 if p_new_bytes is null or p_new_count is null or
  not ((p_new_count=0 and p_new_bytes=0) or (p_new_count=1 and p_new_bytes between 1 and 10485760)) then
  raise exception 'Invalid storage admission' using errcode='22023';
 end if;
 select * into strict g from tw_identity.storage_attempt_budget_v2 where singleton for update;
 select quota_bytes into strict q from tw_identity.attachment_destinations
 where id=p_destination and enabled and verified_at is not null for update;
 select * into strict d from tw_identity.storage_destination_budget_v2 where destination_id=p_destination for update;
 charged:=tw_identity.destination_charged_bytes(p_destination);
 if charged is null or charged<0 or charged>q then raise exception 'Storage capacity exceeded' using errcode='40001';end if;
 select count(*),coalesce(sum(expected_bytes),0) into n,total from tw_identity.storage_attempts_v2 where published_at is null;
 select count(*),coalesce(sum(expected_bytes),0) into dn,dt from tw_identity.storage_attempts_v2 where destination_id=p_destination and published_at is null;
 if n+p_new_count>g.max_held_attempts or total+p_new_bytes>g.max_held_bytes
 or dn+p_new_count>d.max_held_attempts or dt+p_new_bytes>d.max_held_bytes then
  raise exception 'Storage admission capacity exceeded' using errcode='40001';
 end if;
end $f$;



-- Evidence-only context. No live user session needed to record known
-- bytes; original machine must be live and authorized. No publication.
-- Lock canonical reservation first under global admission lock; compare
-- all immutable facts and existing claim before recording positive evidence.
create function tw_identity.storage_single_record_v2(p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'single' or a.phase<>'executing' or a.published_at is not null or
 not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and operation_id=p_operation
 and sequence=1 and action='put' and state='spent' and intent_digest=p_intent) then
 raise exception 'Observation unavailable' using errcode='40001';end if;
 if a.applicant_reservation_id is not null then
  select * into strict r from tw_identity.attachment_reservations where id=a.applicant_reservation_id for update;
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision or t.state<>'claimed' or t.generation is not null
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  perform tw_identity.record_attachment_stored(r.id,a.attempt_id,a.object_id,p_generation);
 else
  select * into strict o from tw_identity.approval_output_reservations where id=a.output_reservation_id for update;
  if o.released_at is not null or o.draft_id is distinct from a.output_draft_id or o.attempt_id is distinct from a.attempt_id
   or o.claim_revision is distinct from a.draft_revision or o.generation is not null or o.committed_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  perform tw_identity.record_output_stored(o.id,a.attempt_id,a.object_id,p_generation);
 end if;
 if tw_identity.storage_observe_v2(p_attempt,p_operation,p_intent,p_result,p_generation) is distinct from true then
  raise exception 'Observation conflict' using errcode='40001';end if;
 return true;
end $f$;

-- Positive result provenance is a trusted machine responsibility; SQL
-- cannot authenticate a B2 HTTP response merely from a supplied digest.
-- Publication requires fresh live domain authorization and exact readback.
create function tw_identity.storage_publish_single_v2(p_actor uuid,p_session uuid,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype; d tw_identity.approval_output_drafts%rowtype;
 v jsonb; slot uuid;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'single' or a.phase<>'stored' or a.published_at is not null or a.expires_at<=clock_timestamp()
 or p_actor is distinct from a.actor_id or p_session is distinct from a.session_id or tw_identity.actor() is distinct from a.actor_id
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from a.session_id::text
 or (p_generation,p_bytes,p_sha256,p_mime) is distinct from (a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime)
 or not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or tw_identity.runtime_destination_configured(a.destination_id) is distinct from true
 or (select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id)<>1
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and sequence=1 and action='put' and state='acknowledged' and result_digest is not null)
 then raise exception 'Publication unavailable' using errcode='42501';end if;
 if a.applicant_reservation_id is not null then
  r:=tw_identity.attachment_transfer_context(a.applicant_reservation_id,a.draft_revision);
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state<>'stored' or t.generation is distinct from a.generation then raise exception 'Publication scope conflict' using errcode='40001';end if;
  slot:=r.slot_id;
  v:=tw_identity.commit_verified_attachment(r.id,a.attempt_id,a.draft_revision,a.object_id,p_generation,p_bytes,p_sha256,p_mime);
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
   then raise exception 'Publication scope conflict' using errcode='40001';end if;
  slot:=o.slot_id;
  v:=tw_identity.service_commit_verified_output(a.submission_id,a.output_draft_id,o.id,a.attempt_id,a.draft_revision,a.object_id,p_generation,p_bytes,p_sha256,p_mime);
 end if;
 -- Exact existing redacted receipt. The committed record and release of
 -- the extra admission hold are atomic. Never release reservation bytes.
 if jsonb_typeof(v) is distinct from 'object' or
 (select array_agg(k order by k) from jsonb_object_keys(v) k) is distinct from
 (case when a.output_draft_id is null then array['attachmentId','bytes','mime','revision','slotId','submissionId']
 else array['attachmentId','bytes','draftId','mime','revision','slotId','submissionId'] end)
 or (v->>'attachmentId' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') is not true
 or v->>'submissionId' is distinct from a.submission_id::text or v->>'draftId' is distinct from a.output_draft_id::text
 or v->>'slotId' is distinct from slot::text or v->>'revision' is distinct from (a.draft_revision+1)::text
 or v->>'bytes' is distinct from a.expected_bytes::text or v->>'mime' is distinct from a.expected_mime
 then raise exception 'Publication receipt conflict' using errcode='40001';end if;
 update tw_identity.storage_attempts_v2 set published_at=clock_timestamp(),publication_receipt=v
 where attempt_id=a.attempt_id and published_at is null and phase='stored' and generation=p_generation;
 if not found then raise exception 'Publication conflict' using errcode='40001';end if;
 return v;
end $f$;

-- Fixed machine wrappers; no direct browser authorization or grants.
create function tw_attachment_http_private.observe_single_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare m text:=current_setting('tw.runtime_destinations',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 v:=tw_identity.storage_single_record_v2(p_attempt,p_operation,p_intent,p_result,p_generation);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 return v;
end $f$;
create function tw_attachment_http_private.unknown_single_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare m text:=current_setting('tw.runtime_destinations',true); a tw_identity.storage_attempts_v2%rowtype;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'single' or a.published_at is not null or not exists(select 1 from jsonb_array_elements(current_setting('tw.runtime_destinations',true)::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 then raise exception 'Scope denied' using errcode='42501';end if;
 perform tw_identity.storage_mark_unknown_v2(p_attempt,p_operation,p_intent);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 return true;
end $f$;
create function tw_attachment_http_private.publish_single_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_publish_single_v2(p_actor,p_session,p_attempt,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;

-- Fixed invoker entrypoints for the dedicated v2 machine client; denied to
-- all application roles. No activation or EXECUTE grants in this draft.
create function public.tw_attachment_http_v2_claim(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_kind text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.claim_v2(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind) $f$;
create function public.tw_attachment_http_v2_spend(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.spend_v2(p_actor,p_session,p_manifest,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256) $f$;
create function public.tw_attachment_http_v2_observe_single(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.observe_single_v2(p_manifest,p_attempt,p_operation,p_intent,p_result,p_generation) $f$;
create function public.tw_attachment_http_v2_unknown_single(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.unknown_single_v2(p_manifest,p_attempt,p_operation,p_intent) $f$;
create function public.tw_attachment_http_v2_publish_single(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.publish_single_v2(p_actor,p_session,p_manifest,p_attempt,p_generation,p_bytes,p_sha256,p_mime) $f$;
revoke all on function tw_identity.storage_single_record_v2(uuid,uuid,text,text,text),tw_identity.storage_publish_single_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text),tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text),
 tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 public.tw_attachment_http_v2_claim(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text),
 public.tw_attachment_http_v2_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text),
 public.tw_attachment_http_v2_observe_single(jsonb,uuid,uuid,text,text,text),
 public.tw_attachment_http_v2_unknown_single(jsonb,uuid,uuid,text),
 public.tw_attachment_http_v2_publish_single(uuid,uuid,jsonb,uuid,text,bigint,text,text)
 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- No new grants, owner assignment, cleanup, receipt replay or production activation.
rollback;
