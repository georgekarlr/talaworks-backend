-- 13D9F: inert v2 multipart extension after 13D9B/C/D/E.
begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
do $interlock$ begin
 raise exception '13D9F draft: requires reviewed cutover, role ownership, provenance and recovery';
end $interlock$;
-- No legacy multipart ledger row is created. v2 attempt ID is the private
-- provider metadata session and opaque application multipart session ID.
create function tw_identity.storage_multipart_live_v2(p_actor uuid,p_session uuid,p_attempt uuid) returns tw_identity.storage_attempts_v2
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
 if a.transfer_kind<>'multipart' or a.published_at is not null or a.expires_at<=clock_timestamp()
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


create function tw_identity.storage_multipart_parts_v2(p_attempt uuid) returns jsonb
language sql stable security invoker set search_path='' as $f$
 select coalesce(jsonb_agg(jsonb_build_object('partNumber',d.part_number,'offset',(d.part_number-1)::bigint*a.part_bytes,
 'bytes',d.part_length,'sha1',d.part_sha1,'sha256',d.part_sha256) order by d.part_number),'[]'::jsonb)
 from tw_identity.storage_dispatch_v2 d join tw_identity.storage_attempts_v2 a on a.attempt_id=d.attempt_id
 where d.attempt_id=p_attempt and d.action='part' and d.state='acknowledged'
$f$;
create function tw_identity.storage_multipart_work_v2(p_actor uuid,p_session uuid,p_attempt uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype; slot uuid; parts jsonb; n integer; pending integer; blocked boolean; finishing boolean;
begin
 a:=tw_identity.storage_multipart_live_v2(p_actor,p_session,p_attempt);
 if a.submission_id is distinct from p_submission or a.output_draft_id is distinct from p_draft
 or coalesce(a.applicant_reservation_id,a.output_reservation_id) is distinct from p_res
 or coalesce(a.case_revision,a.draft_revision) is distinct from p_case_revision or a.draft_revision is distinct from p_revision
 then raise exception 'Multipart scope denied' using errcode='42501';end if;
 if p_draft is null then select slot_id into strict slot from tw_identity.attachment_reservations where id=p_res;
 else select slot_id into strict slot from tw_identity.approval_output_reservations where id=p_res;end if;
 parts:=tw_identity.storage_multipart_parts_v2(p_attempt);n:=jsonb_array_length(parts);
 select part_number into pending from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and action='part' and state<>'acknowledged';
 blocked:=exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and state<>'acknowledged');
 finishing:=exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and action='finish');
 return jsonb_build_object('claim',jsonb_build_object('reservationId',p_res,'attemptId',a.attempt_id,'objectId',a.object_id,
 'destinationId',a.destination_id,'draftRevision',a.draft_revision,'expectedBytes',a.expected_bytes,'expectedSha256',a.expected_sha256,
 'expectedMime',a.expected_mime,'allowedMimeTypes',jsonb_build_array(a.expected_mime),'expiresAt',floor(extract(epoch from a.expires_at)*1000)::bigint),
 'slotId',slot,'mode',a.mode,'fingerprint',a.fingerprint,'providerId',a.provider_session,'generation',a.generation,
 'intents',parts,'dispatchable',not blocked and a.phase in ('reserved','executing'),'progress',
 jsonb_build_object('sessionId',a.attempt_id,'bytes',a.expected_bytes,'partBytes',a.part_bytes,'partCount',a.part_count,
 'state',case when a.provider_session is null then 'start_pending' when finishing then 'finalize_pending' else 'uploading' end,
 'confirmedParts',n,'confirmedBytes',least(a.expected_bytes,n::bigint*a.part_bytes),'pendingPart',pending));
end $f$;

-- Provider reference and full ordered finish list must match canonical
-- positive observations in the same transaction that spends permission.
create function tw_identity.storage_multipart_spend_v2(p_actor uuid,p_session uuid,p_attempt uuid,p_operation uuid,p_sequence integer,
 p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text,p_provider text,p_parts jsonb)
 returns boolean language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
begin
 a:=tw_identity.storage_multipart_live_v2(p_actor,p_session,p_attempt);
 if p_action is null or p_action not in ('start','part','finish')
 or a.phase not in ('reserved','executing')
 or (p_action='start' and (p_provider is not null or a.provider_session is not null))
 or (p_action in ('part','finish') and (p_provider is null or p_provider is distinct from a.provider_session))
 or (p_action<>'finish' and p_parts is not null)
 or (p_action='finish' and (jsonb_typeof(p_parts) is distinct from 'array' or jsonb_array_length(p_parts)<>a.part_count
 or p_parts is distinct from tw_identity.storage_multipart_parts_v2(p_attempt)))
 then raise exception 'Multipart operation conflict' using errcode='40001';end if;
 perform tw_identity.storage_check_budget_v2(a.destination_id,0,0);
 return tw_identity.storage_authorized_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256);
end $f$;

create function tw_identity.storage_multipart_record_v2(p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype; op tw_identity.storage_dispatch_v2%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 select * into strict op from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and operation_id=p_operation;
 if a.transfer_kind<>'multipart' or a.phase<>'executing' or a.published_at is not null or
 not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and operation_id=p_operation
 and action in ('start','part','finish') and state='spent' and intent_digest=p_intent) then
 raise exception 'Observation unavailable' using errcode='40001';end if;
 if a.applicant_reservation_id is not null then
  select * into strict r from tw_identity.attachment_reservations where id=a.applicant_reservation_id for update;
  select * into strict t from tw_identity.attachment_transfer_attempts where reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision or t.state<>'claimed' or t.generation is not null
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  if op.action='finish' then perform tw_identity.record_attachment_stored(r.id,a.attempt_id,a.object_id,p_generation);end if;
 else
  select * into strict o from tw_identity.approval_output_reservations where id=a.output_reservation_id for update;
  if o.released_at is not null or o.draft_id is distinct from a.output_draft_id or o.attempt_id is distinct from a.attempt_id
   or o.claim_revision is distinct from a.draft_revision or o.generation is not null or o.committed_at is not null
   or (o.destination_id,o.object_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  if op.action='finish' then perform tw_identity.record_output_stored(o.id,a.attempt_id,a.object_id,p_generation);end if;
 end if;
 if tw_identity.storage_observe_v2(p_attempt,p_operation,p_intent,p_result,p_generation) is distinct from true then
  raise exception 'Observation conflict' using errcode='40001';end if;
 return true;
end $f$;


create function tw_identity.storage_publish_multipart_v2(p_actor uuid,p_session uuid,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype; d tw_identity.approval_output_drafts%rowtype;
 v jsonb; slot uuid;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 perform tw_identity.require_multipart_ledger();
 if a.transfer_kind<>'multipart' or a.generation is distinct from a.provider_session or a.phase<>'stored' or a.published_at is not null or a.expires_at<=clock_timestamp()
 or p_actor is distinct from a.actor_id or p_session is distinct from a.session_id or tw_identity.actor() is distinct from a.actor_id
 or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from a.session_id::text
 or (p_generation,p_bytes,p_sha256,p_mime) is distinct from (a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime)
 or not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or tw_identity.runtime_destination_configured(a.destination_id) is distinct from true
 or (select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id)<>a.part_count+2
 or exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and (state<>'acknowledged' or result_digest is null))
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and sequence=1 and action='start')
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and sequence=a.part_count+2 and action='finish')
 or (select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id and action='part' and sequence=part_number+1 and part_number between 1 and a.part_count and part_length=least(a.part_bytes,a.expected_bytes-(part_number-1)::bigint*a.part_bytes))<>a.part_count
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


create function tw_attachment_http_private.observe_multipart_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare m text:=current_setting('tw.runtime_destinations',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 v:=tw_identity.storage_multipart_record_v2(p_attempt,p_operation,p_intent,p_result,p_generation);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 return v;
end $f$;

create function tw_attachment_http_private.unknown_multipart_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare m text:=current_setting('tw.runtime_destinations',true); a tw_identity.storage_attempts_v2%rowtype;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'multipart' or a.published_at is not null or not exists(select 1 from jsonb_array_elements(current_setting('tw.runtime_destinations',true)::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 then raise exception 'Scope denied' using errcode='42501';end if;
 perform tw_identity.storage_mark_unknown_v2(p_attempt,p_operation,p_intent);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 return true;
end $f$;

create function tw_attachment_http_private.publish_multipart_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_publish_multipart_v2(p_actor,p_session,p_attempt,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;


create function tw_attachment_http_private.multipart_work_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_work_v2(p_actor,p_session,p_attempt,p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
create function tw_attachment_http_private.multipart_spend_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,
 p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text,p_provider text,p_parts jsonb)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',c,true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256,p_provider,p_parts);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
create function public.tw_attachment_http_v2_multipart_work(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_work_v2(p_actor,p_session,p_manifest,p_attempt,p_submission,p_draft,p_res,p_case_revision,p_revision) $f$;
create function public.tw_attachment_http_v2_multipart_spend(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text,p_provider text,p_parts jsonb)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_spend_v2(p_actor,p_session,p_manifest,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256,p_provider,p_parts) $f$;
create function public.tw_attachment_http_v2_multipart_observe(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.observe_multipart_v2(p_manifest,p_attempt,p_operation,p_intent,p_result,p_generation) $f$;
create function public.tw_attachment_http_v2_multipart_unknown(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.unknown_multipart_v2(p_manifest,p_attempt,p_operation,p_intent) $f$;
create function public.tw_attachment_http_v2_multipart_publish(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.publish_multipart_v2(p_actor,p_session,p_manifest,p_attempt,p_generation,p_bytes,p_sha256,p_mime) $f$;
revoke all on function
 tw_identity.storage_multipart_live_v2(uuid,uuid,uuid),tw_identity.storage_multipart_parts_v2(uuid),
 tw_identity.storage_multipart_work_v2(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_multipart_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 tw_identity.storage_multipart_record_v2(uuid,uuid,text,text,text),tw_identity.storage_publish_multipart_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer),
 tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text),
 tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text),
 tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 public.tw_attachment_http_v2_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer),
 public.tw_attachment_http_v2_multipart_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 public.tw_attachment_http_v2_multipart_observe(jsonb,uuid,uuid,text,text,text),
 public.tw_attachment_http_v2_multipart_unknown(jsonb,uuid,uuid,text),
 public.tw_attachment_http_v2_multipart_publish(uuid,uuid,jsonb,uuid,text,bigint,text,text)
 from public,anon,authenticated,service_role,tw_attachment_http_transfer,tw_attachment_http_cleanup;
-- No public grants, role changes, cleanup or receipt replay.
rollback;
