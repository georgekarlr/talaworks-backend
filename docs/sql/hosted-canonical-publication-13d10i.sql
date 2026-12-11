-- 13D10I: inactive canonical publication and receipt continuity.
-- No external execution, budgets, machine issuance, cleanup or gates.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
DO $preflight$
BEGIN
 IF current_database()<>'postgres' OR current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Unexpected installer';END IF;
 LOCK TABLE tw_attachment_http_private.registry,tw_identity.data_intake_gate,tw_identity.storage_attempt_budget_v2,tw_identity.storage_destination_budget_v2,tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2,tw_identity.attachment_reservations,tw_identity.approval_output_reservations,tw_identity.attachment_transfer_attempts,tw_identity.committed_attachments IN ACCESS EXCLUSIVE MODE;
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid JOIN pg_catalog.pg_roles mm ON mm.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE rr.rolname='tw_attachment_http_owner' AND mm.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=1 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid WHERE rr.rolname='tw_attachment_http_owner')=1) OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL pg_catalog.jsonb_each(pg_catalog.to_jsonb(g)) j WHERE j.key ~ 'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM pg_roles rr WHERE rr.rolname IN ('tw_attachment_http_transfer','tw_attachment_http_cleanup') AND pg_has_role('authenticator',rr.oid,'MEMBER'))
 OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname IN ('tw_attachment_api_login','tw_attachment_cleanup_login') AND rolcanlogin)
 OR has_schema_privilege('supabase_auth_admin','tw_attachment_http_private','USAGE')
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.committed_attachments)
 THEN RAISE EXCEPTION 'Publication requires inactive empty ledger';END IF;
 IF EXISTS(SELECT 1 FROM (VALUES ('tw_identity.storage_single_record_v2(uuid,uuid,text,text,text)'),('tw_identity.storage_multipart_record_v2(uuid,uuid,text,text,text)'),('tw_identity.storage_publish_single_v2(uuid,uuid,uuid,text,bigint,text,text)'),('tw_identity.storage_publish_multipart_v2(uuid,uuid,uuid,text,bigint,text,text)'),('tw_identity.storage_multipart_live_v2(uuid,uuid,uuid)'),('tw_identity.storage_multipart_parts_v2(uuid)'),('tw_identity.storage_multipart_work_v2(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer)'),('tw_identity.storage_multipart_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb)'),('tw_identity.storage_multipart_discover_v2(uuid,uuid,uuid,uuid,uuid,integer,integer)'),('tw_identity.storage_receipt_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)'),('tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text)'),('tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text)'),('tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text)'),('tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text)'),('tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text)'),('tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text)'),('tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer)'),('tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb)'),('tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)'),('tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)'),('public.tw_attachment_http_v2_observe_single(jsonb,uuid,uuid,text,text,text)'),('public.tw_attachment_http_v2_unknown_single(jsonb,uuid,uuid,text)'),('public.tw_attachment_http_v2_publish_single(uuid,uuid,jsonb,uuid,text,bigint,text,text)'),('public.tw_attachment_http_v2_multipart_observe(jsonb,uuid,uuid,text,text,text)'),('public.tw_attachment_http_v2_multipart_unknown(jsonb,uuid,uuid,text)'),('public.tw_attachment_http_v2_multipart_publish(uuid,uuid,jsonb,uuid,text,bigint,text,text)'),('public.tw_attachment_http_v2_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer)'),('public.tw_attachment_http_v2_multipart_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb)'),('public.tw_attachment_http_v2_multipart_discover(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)'),('public.tw_attachment_http_v2_receipt(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)')) v(sig) WHERE to_regprocedure(v.sig) IS NOT NULL)
 OR EXISTS(SELECT 1 FROM (VALUES ('tw_identity.record_attachment_stored(uuid,uuid,uuid,text)'),('tw_identity.record_output_stored(uuid,uuid,uuid,text)'),('tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'),('tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text)')) v(sig) LEFT JOIN pg_proc p ON p.oid=to_regprocedure(v.sig) WHERE p.oid IS NULL OR NOT p.prosecdef OR p.proowner<>(SELECT oid FROM pg_roles WHERE rolname='postgres'))
 THEN RAISE EXCEPTION 'Publication dependency or collision';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid='tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef AND p.provolatile='v' AND p.proacl::text='{postgres=X/postgres,tw_attachment_service=X/postgres}' AND btrim(p.prosrc,E' \n\r\t')=$old$declare r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype; c tw_identity.committed_attachments%rowtype;
begin
 r:=tw_identity.attachment_transfer_context(p_res,p_revision);
 select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id and attempt_id=p_attempt and draft_revision=p_revision and state='stored' for update;
 if not found or p_object is distinct from r.object_id or p_generation is distinct from t.generation or p_bytes is distinct from r.expected_bytes or p_sha256 is distinct from r.expected_sha256 or p_mime is distinct from r.expected_mime then raise exception 'Verification mismatch' using errcode='42501';end if;
 -- Trusted service evidence only, never a browser-supplied clean flag.
 insert into tw_identity.committed_attachments(reservation_id) values(r.id) returning * into c;
 update tw_identity.attachment_transfer_attempts set state='committed',committed_at=clock_timestamp() where reservation_id=r.id;
 update tw_identity.data_submissions set revision=revision+1,updated_at=now() where id=r.submission_id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(r.applicant_id,r.org_id,'attachment_committed',r.submission_id);
 return jsonb_build_object('attachmentId',c.id,'submissionId',r.submission_id,'slotId',r.slot_id,'revision',p_revision+1,'bytes',r.expected_bytes,'mime',r.expected_mime);
end$old$)
 THEN RAISE EXCEPTION 'Canonical attachment commit baseline';END IF;
END $preflight$;
CREATE OR REPLACE FUNCTION tw_identity.commit_verified_attachment(p_res uuid,p_attempt uuid,p_revision integer,p_object uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $commit$
declare r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype; c tw_identity.committed_attachments%rowtype;
begin
 r:=tw_identity.attachment_transfer_context(p_res,p_revision);
 select * into t from tw_identity.attachment_transfer_attempts where reservation_id=r.id and attempt_id=p_attempt and draft_revision=p_revision and state='stored' for update;
 if not found or p_object is distinct from r.object_id or p_generation is distinct from t.generation or p_bytes is distinct from r.expected_bytes or p_sha256 is distinct from r.expected_sha256 or p_mime is distinct from r.expected_mime then raise exception 'Verification mismatch' using errcode='42501';end if;
 -- Trusted service evidence only, never a browser-supplied clean flag.
 insert into tw_identity.committed_attachments(reservation_id) values(r.id) returning * into c;
 update tw_identity.attachment_transfer_attempts set state='committed',committed_at=c.committed_at where reservation_id=r.id;
 update tw_identity.data_submissions set revision=revision+1,updated_at=now() where id=r.submission_id;
 insert into tw_identity.audit(actor_id,org_id,event,target_id) values(r.applicant_id,r.org_id,'attachment_committed',r.submission_id);
 return jsonb_build_object('attachmentId',c.id,'submissionId',r.submission_id,'slotId',r.slot_id,'revision',p_revision+1,'bytes',r.expected_bytes,'mime',r.expected_mime);
end
$commit$;
create function tw_identity.storage_single_record_v2(p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'single' or a.phase<>'executing' or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or
 not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and operation_id=p_operation
 and sequence=1 and action='put' and state='spent' and intent_digest=p_intent) then
 raise exception 'Observation unavailable' using errcode='40001';end if;
 if a.applicant_reservation_id is not null then
  select q.id,q.submission_id,q.applicant_id,q.released_at,q.destination_id,q.object_id,q.slot_id,q.expected_bytes,q.expected_sha256,q.expected_mime,q.expires_at into strict r.id,r.submission_id,r.applicant_id,r.released_at,r.destination_id,r.object_id,r.slot_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at from tw_identity.attachment_reservations q where q.id=a.applicant_reservation_id for update;
  select q.attempt_id,q.state,q.generation,q.draft_revision,q.committed_at into strict t.attempt_id,t.state,t.generation,t.draft_revision,t.committed_at from tw_identity.attachment_transfer_attempts q where q.reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.slot_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision or t.state<>'claimed' or t.generation is not null
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  perform tw_identity.record_attachment_stored(r.id,a.attempt_id,a.object_id,p_generation);
 else
  select q.id,q.draft_id,q.released_at,q.attempt_id,q.claim_revision,q.generation,q.committed_at,q.destination_id,q.object_id,q.slot_id,q.expected_bytes,q.expected_sha256,q.expected_mime,q.expires_at into strict o.id,o.draft_id,o.released_at,o.attempt_id,o.claim_revision,o.generation,o.committed_at,o.destination_id,o.object_id,o.slot_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at from tw_identity.approval_output_reservations q where q.id=a.output_reservation_id for update;
  if o.released_at is not null or o.draft_id is distinct from a.output_draft_id or o.attempt_id is distinct from a.attempt_id
   or o.claim_revision is distinct from a.draft_revision or o.generation is not null or o.committed_at is not null
   or (o.destination_id,o.object_id,o.slot_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  perform tw_identity.record_output_stored(o.id,a.attempt_id,a.object_id,p_generation);
 end if;
 if tw_identity.storage_observe_v2(p_attempt,p_operation,p_intent,p_result,p_generation) is distinct from true then
  raise exception 'Observation conflict' using errcode='40001';end if;
 return true;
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
 if a.transfer_kind<>'multipart' or a.phase<>'executing' or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or
 not exists(select 1 from jsonb_array_elements(nullif(current_setting('tw.runtime_destinations',true),'')::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 or tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint) is distinct from true
 or not exists(select 1 from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and operation_id=p_operation
 and action in ('start','part','finish') and state='spent' and intent_digest=p_intent) then
 raise exception 'Observation unavailable' using errcode='40001';end if;
 if a.applicant_reservation_id is not null then
  select q.id,q.submission_id,q.applicant_id,q.released_at,q.destination_id,q.object_id,q.slot_id,q.expected_bytes,q.expected_sha256,q.expected_mime,q.expires_at into strict r.id,r.submission_id,r.applicant_id,r.released_at,r.destination_id,r.object_id,r.slot_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at from tw_identity.attachment_reservations q where q.id=a.applicant_reservation_id for update;
  select q.attempt_id,q.state,q.generation,q.draft_revision,q.committed_at into strict t.attempt_id,t.state,t.generation,t.draft_revision,t.committed_at from tw_identity.attachment_transfer_attempts q where q.reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.slot_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision or t.state<>'claimed' or t.generation is not null
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  if op.action='finish' then perform tw_identity.record_attachment_stored(r.id,a.attempt_id,a.object_id,p_generation);end if;
 else
  select q.id,q.draft_id,q.released_at,q.attempt_id,q.claim_revision,q.generation,q.committed_at,q.destination_id,q.object_id,q.slot_id,q.expected_bytes,q.expected_sha256,q.expected_mime,q.expires_at into strict o.id,o.draft_id,o.released_at,o.attempt_id,o.claim_revision,o.generation,o.committed_at,o.destination_id,o.object_id,o.slot_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at from tw_identity.approval_output_reservations q where q.id=a.output_reservation_id for update;
  if o.released_at is not null or o.draft_id is distinct from a.output_draft_id or o.attempt_id is distinct from a.attempt_id
   or o.claim_revision is distinct from a.draft_revision or o.generation is not null or o.committed_at is not null
   or (o.destination_id,o.object_id,o.slot_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   then raise exception 'Observation scope conflict' using errcode='40001';end if;
  if op.action='finish' then perform tw_identity.record_output_stored(o.id,a.attempt_id,a.object_id,p_generation);end if;
 end if;
 if tw_identity.storage_observe_v2(p_attempt,p_operation,p_intent,p_result,p_generation) is distinct from true then
  raise exception 'Observation conflict' using errcode='40001';end if;
 return true;
end $f$;

create function tw_identity.storage_publish_single_v2(p_actor uuid,p_session uuid,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype;
 r tw_identity.attachment_reservations%rowtype; t tw_identity.attachment_transfer_attempts%rowtype;
 o tw_identity.approval_output_reservations%rowtype; d tw_identity.approval_output_drafts%rowtype;
 v jsonb; slot uuid;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'single' or a.phase<>'stored' or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or a.expires_at<=clock_timestamp()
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
  select q.attempt_id,q.state,q.generation,q.draft_revision,q.committed_at into strict t.attempt_id,t.state,t.generation,t.draft_revision,t.committed_at from tw_identity.attachment_transfer_attempts q where q.reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.slot_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state<>'stored' or t.generation is distinct from a.generation then raise exception 'Publication scope conflict' using errcode='40001';end if;
  slot:=r.slot_id;
  v:=tw_identity.commit_verified_attachment(r.id,a.attempt_id,a.draft_revision,a.object_id,p_generation,p_bytes,p_sha256,p_mime);
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(a.submission_id,a.output_draft_id);
  o:=tw_identity.output_transfer_context(a.output_draft_id,a.output_reservation_id,a.draft_revision);
  select q.submission_id,q.case_revision,q.author_id into strict d.submission_id,d.case_revision,d.author_id from tw_identity.approval_output_drafts q where q.id=a.output_draft_id;
  if d.submission_id is distinct from a.submission_id or d.author_id is distinct from a.actor_id or d.case_revision is distinct from a.case_revision
   or o.released_at is not null or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is not null
   or (o.destination_id,o.object_id,o.slot_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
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
 or slot is distinct from a.slot_id or v->>'slotId' is distinct from a.slot_id::text or v->>'revision' is distinct from (a.draft_revision+1)::text
 or v->>'bytes' is distinct from a.expected_bytes::text or v->>'mime' is distinct from a.expected_mime
 then raise exception 'Publication receipt conflict' using errcode='40001';end if;
 update tw_identity.storage_attempts_v2 set published_at=clock_timestamp(),publication_receipt=v
 where attempt_id=a.attempt_id and published_at is null and phase='stored' and generation=p_generation;
 if not found then raise exception 'Publication conflict' using errcode='40001';end if;
 return v;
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
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled) then raise exception 'Multipart commit unavailable' using errcode='42501';end if;
 if a.transfer_kind<>'multipart' or a.generation is distinct from a.provider_session or a.phase<>'stored' or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or a.expires_at<=clock_timestamp()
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
  select q.attempt_id,q.state,q.generation,q.draft_revision,q.committed_at into strict t.attempt_id,t.state,t.generation,t.draft_revision,t.committed_at from tw_identity.attachment_transfer_attempts q where q.reservation_id=r.id for update;
  if r.released_at is not null or r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or (r.destination_id,r.object_id,r.slot_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state<>'stored' or t.generation is distinct from a.generation then raise exception 'Publication scope conflict' using errcode='40001';end if;
  slot:=r.slot_id;
  v:=tw_identity.commit_verified_attachment(r.id,a.attempt_id,a.draft_revision,a.object_id,p_generation,p_bytes,p_sha256,p_mime);
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(a.submission_id,a.output_draft_id);
  o:=tw_identity.output_transfer_context(a.output_draft_id,a.output_reservation_id,a.draft_revision);
  select q.submission_id,q.case_revision,q.author_id into strict d.submission_id,d.case_revision,d.author_id from tw_identity.approval_output_drafts q where q.id=a.output_draft_id;
  if d.submission_id is distinct from a.submission_id or d.author_id is distinct from a.actor_id or d.case_revision is distinct from a.case_revision
   or o.released_at is not null or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is not null
   or (o.destination_id,o.object_id,o.slot_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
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
 or slot is distinct from a.slot_id or v->>'slotId' is distinct from a.slot_id::text or v->>'revision' is distinct from (a.draft_revision+1)::text
 or v->>'bytes' is distinct from a.expected_bytes::text or v->>'mime' is distinct from a.expected_mime
 then raise exception 'Publication receipt conflict' using errcode='40001';end if;
 update tw_identity.storage_attempts_v2 set published_at=clock_timestamp(),publication_receipt=v
 where attempt_id=a.attempt_id and published_at is null and phase='stored' and generation=p_generation;
 if not found then raise exception 'Publication conflict' using errcode='40001';end if;
 return v;
end $f$;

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
 if not exists(select 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled) then raise exception 'Multipart commit unavailable' using errcode='42501';end if;
 if a.transfer_kind<>'multipart' or a.recovery_frozen_at is not null or a.cleaned_at is not null or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or a.expires_at<=clock_timestamp()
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
  select q.attempt_id,q.state,q.generation,q.draft_revision,q.committed_at into strict t.attempt_id,t.state,t.generation,t.draft_revision,t.committed_at from tw_identity.attachment_transfer_attempts q where q.reservation_id=r.id for update;
  if r.released_at is not null or r.applicant_id is distinct from a.actor_id or r.submission_id is distinct from a.submission_id
   or (r.destination_id,r.object_id,r.slot_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision
   or t.state is distinct from (case when a.phase='stored' then 'stored' else 'claimed' end) or t.generation is distinct from a.generation then raise exception 'Claim conflict' using errcode='40001';end if;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(a.submission_id,a.output_draft_id);
  o:=tw_identity.output_transfer_context(a.output_draft_id,a.output_reservation_id,a.draft_revision);
  select q.submission_id,q.case_revision,q.author_id into strict d.submission_id,d.case_revision,d.author_id from tw_identity.approval_output_drafts q where q.id=a.output_draft_id;
  if d.submission_id is distinct from a.submission_id or d.author_id is distinct from a.actor_id or d.case_revision is distinct from a.case_revision
   or o.released_at is not null or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is not null
   or (o.destination_id,o.object_id,o.slot_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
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
 slot:=a.slot_id;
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

create function tw_identity.storage_multipart_discover_v2(
 p_actor uuid,p_session uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer
) returns jsonb language plpgsql security invoker set search_path='' as $f$
declare a tw_identity.storage_attempts_v2%rowtype; w jsonb;
begin
 perform tw_identity.storage_lock_budget_v2();
 perform tw_identity.require_multipart_ledger();
 if tw_identity.actor() is distinct from p_actor or current_setting('request.jwt.claims',true)::jsonb->>'session_id' is distinct from p_session::text or not exists(select 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled) then raise exception 'Multipart scope denied' using errcode='42501';end if;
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
   and case_revision=p_case_revision and author_id=p_actor) then raise exception 'Scope denied' using errcode='42501';end if;
 end if;
 select * into a from tw_identity.storage_attempts_v2 where
  (p_draft is null and applicant_reservation_id=p_res) or (p_draft is not null and output_reservation_id=p_res);
 if not found then return null;end if;
 w:=tw_identity.storage_multipart_work_v2(p_actor,p_session,a.attempt_id,p_submission,p_draft,p_res,p_case_revision,p_revision);
 -- Only the existing redacted progress contract. No provider generation,
 -- intent digests, private object ID or credentials in discovery response.
 return w->'progress';
end $f$;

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
  if not exists(select 1 from tw_identity.data_intake_gate where singleton and multipart_commit_enabled) then raise exception 'Multipart receipt unavailable' using errcode='42501';end if;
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
   if not exists(select 1 from tw_identity.approval_output_drafts
    where id=p_draft and submission_id=p_submission and author_id=p_actor and (p_case_revision is null or case_revision=p_case_revision)) then raise exception 'Receipt scope denied' using errcode='42501';end if;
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
 or (select count(*) from tw_identity.storage_dispatch_v2 where attempt_id=a.attempt_id)<>(case when p_kind='single' then 1 else a.part_count+2 end)
 then raise exception 'Receipt inconsistent' using errcode='40001';end if;
 if p_draft is null then
  r:=tw_identity.attachment_transfer_context(p_res,p_revision+1);
  select q.attempt_id,q.state,q.generation,q.draft_revision,q.committed_at into strict t.attempt_id,t.state,t.generation,t.draft_revision,t.committed_at from tw_identity.attachment_transfer_attempts q where q.reservation_id=p_res for update;
  if r.submission_id is distinct from a.submission_id or r.applicant_id is distinct from a.actor_id
   or r.released_at is not null or r.cleanup_requested_at is not null
   or (r.destination_id,r.object_id,r.slot_id,r.expected_bytes,r.expected_sha256,r.expected_mime,r.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or t.attempt_id is distinct from a.attempt_id or t.draft_revision is distinct from a.draft_revision or t.state<>'committed'
   or t.generation is distinct from a.generation or t.committed_at is null
   then raise exception 'Receipt inconsistent' using errcode='40001';end if;
  -- Canonical commit now binds both records to one timestamp.
  select id into strict canonical_id from tw_identity.committed_attachments where reservation_id=r.id and committed_at=t.committed_at;
  slot:=r.slot_id;
 else
  perform tw_identity.require_staff_output_transfer();
  perform tw_identity.require_output_draft_scope(p_submission,p_draft);
  o:=tw_identity.output_transfer_context(p_draft,p_res,p_revision+1);
  select q.submission_id,q.case_revision,q.author_id into strict d.submission_id,d.case_revision,d.author_id from tw_identity.approval_output_drafts q where q.id=p_draft;
  if d.submission_id is distinct from a.submission_id or d.case_revision is distinct from a.case_revision
   or d.author_id is distinct from a.actor_id or o.released_at is not null or o.cleanup_requested_at is not null
   or (o.destination_id,o.object_id,o.slot_id,o.expected_bytes,o.expected_sha256,o.expected_mime,o.expires_at)
    is distinct from (a.destination_id,a.object_id,a.slot_id,a.expected_bytes,a.expected_sha256,a.expected_mime,a.expires_at)
   or o.attempt_id is distinct from a.attempt_id or o.claim_revision is distinct from a.draft_revision
   or o.generation is distinct from a.generation or o.committed_at is null or o.attachment_id is null
   then raise exception 'Receipt inconsistent' using errcode='40001';end if;
  canonical_id:=o.attachment_id;slot:=o.slot_id;
 end if;
 v:=jsonb_build_object('attachmentId',canonical_id,'submissionId',a.submission_id,'slotId',slot,
 'revision',a.draft_revision+1,'bytes',a.expected_bytes,'mime',a.expected_mime)
 ||case when p_draft is null then '{}'::jsonb else jsonb_build_object('draftId',p_draft) end;
 if slot is distinct from a.slot_id or v is distinct from a.publication_receipt or a.expires_at<=clock_timestamp()
 then raise exception 'Receipt inconsistent' using errcode='40001';end if;
 return v;
end $f$;
create function tw_attachment_http_private.observe_single_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true); mc text:=current_setting('tw.http_machine_claims',true); m text:=current_setting('tw.runtime_destinations',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 v:=tw_identity.storage_single_record_v2(p_attempt,p_operation,p_intent,p_result,p_generation);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;

create function tw_attachment_http_private.unknown_single_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true); mc text:=current_setting('tw.http_machine_claims',true); m text:=current_setting('tw.runtime_destinations',true); a tw_identity.storage_attempts_v2%rowtype;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'single' or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or not exists(select 1 from jsonb_array_elements(current_setting('tw.runtime_destinations',true)::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 then raise exception 'Scope denied' using errcode='42501';end if;
 perform tw_identity.storage_mark_unknown_v2(p_attempt,p_operation,p_intent);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return true;
end $f$;

create function tw_attachment_http_private.publish_single_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_publish_single_v2(p_actor,p_session,p_attempt,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;

create function tw_attachment_http_private.observe_multipart_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true); mc text:=current_setting('tw.http_machine_claims',true); m text:=current_setting('tw.runtime_destinations',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 v:=tw_identity.storage_multipart_record_v2(p_attempt,p_operation,p_intent,p_result,p_generation);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;

create function tw_attachment_http_private.unknown_multipart_v2(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true); mc text:=current_setting('tw.http_machine_claims',true); m text:=current_setting('tw.runtime_destinations',true); a tw_identity.storage_attempts_v2%rowtype;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,true);
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt;
 if a.transfer_kind<>'multipart' or a.published_at is not null or a.recovery_frozen_at is not null or a.cleaned_at is not null or not exists(select 1 from jsonb_array_elements(current_setting('tw.runtime_destinations',true)::jsonb) x
 where x->>'destinationId'=a.destination_id::text and x->>'mode'=a.mode and x->>'fingerprint'=a.fingerprint)
 then raise exception 'Scope denied' using errcode='42501';end if;
 perform tw_identity.storage_mark_unknown_v2(p_attempt,p_operation,p_intent);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return true;
end $f$;

create function tw_attachment_http_private.publish_multipart_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_publish_multipart_v2(p_actor,p_session,p_attempt,p_generation,p_bytes,p_sha256,p_mime);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;

create function tw_attachment_http_private.multipart_work_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_work_v2(p_actor,p_session,p_attempt,p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;

create function tw_attachment_http_private.multipart_spend_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,
 p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text,p_provider text,p_parts jsonb)
 returns boolean language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v boolean;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_spend_v2(p_actor,p_session,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256,p_provider,p_parts);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;

create function tw_attachment_http_private.multipart_discover_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_multipart_discover_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;

create function tw_attachment_http_private.receipt_v2(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_kind text,p_attempt uuid,p_bytes bigint,p_sha256 text)
 returns jsonb language plpgsql security definer set search_path='' as $f$
declare singular text:=current_setting('request.jwt.claim',true); c text:=current_setting('request.jwt.claims',true); s text:=current_setting('request.jwt.claim.sub',true);
 m text:=current_setting('tw.runtime_destinations',true); mc text:=current_setting('tw.http_machine_claims',true); v jsonb;
begin
 if tw_attachment_http_private.machine_ok('transfer') is distinct from true then raise exception 'Machine denied' using errcode='42501';end if;
 perform set_config('tw.http_machine_claims',coalesce(nullif(singular,''),nullif(c,'')),true);
 perform tw_attachment_http_private.bind_manifest(p_manifest,false);
 perform tw_attachment_http_private.bind_actor(p_actor,p_session);
 v:=tw_identity.storage_receipt_v2(p_actor,p_session,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind,p_attempt,p_bytes,p_sha256);
 perform set_config('request.jwt.claim',coalesce(singular,''),true);
 perform set_config('request.jwt.claims',coalesce(c,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(s,''),true);
 perform set_config('tw.runtime_destinations',coalesce(m,''),true);
 perform set_config('tw.http_machine_claims',coalesce(mc,''),true);
 return v;
end $f$;
create function public.tw_attachment_http_v2_observe_single(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.observe_single_v2(p_manifest,p_attempt,p_operation,p_intent,p_result,p_generation) $f$;

create function public.tw_attachment_http_v2_unknown_single(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.unknown_single_v2(p_manifest,p_attempt,p_operation,p_intent) $f$;

create function public.tw_attachment_http_v2_publish_single(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.publish_single_v2(p_actor,p_session,p_manifest,p_attempt,p_generation,p_bytes,p_sha256,p_mime) $f$;

create function public.tw_attachment_http_v2_multipart_observe(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text,p_result text,p_generation text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.observe_multipart_v2(p_manifest,p_attempt,p_operation,p_intent,p_result,p_generation) $f$;

create function public.tw_attachment_http_v2_multipart_unknown(p_manifest jsonb,p_attempt uuid,p_operation uuid,p_intent text)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.unknown_multipart_v2(p_manifest,p_attempt,p_operation,p_intent) $f$;

create function public.tw_attachment_http_v2_multipart_publish(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.publish_multipart_v2(p_actor,p_session,p_manifest,p_attempt,p_generation,p_bytes,p_sha256,p_mime) $f$;

create function public.tw_attachment_http_v2_multipart_work(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_work_v2(p_actor,p_session,p_manifest,p_attempt,p_submission,p_draft,p_res,p_case_revision,p_revision) $f$;

create function public.tw_attachment_http_v2_multipart_spend(p_actor uuid,p_session uuid,p_manifest jsonb,p_attempt uuid,p_operation uuid,p_sequence integer,p_action text,p_intent text,p_part integer,p_length bigint,p_sha1 text,p_sha256 text,p_provider text,p_parts jsonb)
 returns boolean language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_spend_v2(p_actor,p_session,p_manifest,p_attempt,p_operation,p_sequence,p_action,p_intent,p_part,p_length,p_sha1,p_sha256,p_provider,p_parts) $f$;

create function public.tw_attachment_http_v2_multipart_discover(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.multipart_discover_v2(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision) $f$;

create function public.tw_attachment_http_v2_receipt(p_actor uuid,p_session uuid,p_manifest jsonb,p_submission uuid,p_draft uuid,p_res uuid,p_case_revision integer,p_revision integer,p_kind text,p_attempt uuid,p_bytes bigint,p_sha256 text)
 returns jsonb language sql security invoker set search_path='' as $f$ select tw_attachment_http_private.receipt_v2(p_actor,p_session,p_manifest,p_submission,p_draft,p_res,p_case_revision,p_revision,p_kind,p_attempt,p_bytes,p_sha256) $f$;
REVOKE ALL ON FUNCTION tw_identity.storage_single_record_v2(uuid,uuid,text,text,text),
 tw_identity.storage_multipart_record_v2(uuid,uuid,text,text,text),
 tw_identity.storage_publish_single_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_identity.storage_publish_multipart_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_identity.storage_multipart_live_v2(uuid,uuid,uuid),
 tw_identity.storage_multipart_parts_v2(uuid),
 tw_identity.storage_multipart_work_v2(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_multipart_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 tw_identity.storage_multipart_discover_v2(uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_receipt_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text),
 tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text),
 tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text),
 tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text),
 tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text),
 tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer),
 tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),
 tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text),
 public.tw_attachment_http_v2_observe_single(jsonb,uuid,uuid,text,text,text),
 public.tw_attachment_http_v2_unknown_single(jsonb,uuid,uuid,text),
 public.tw_attachment_http_v2_publish_single(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 public.tw_attachment_http_v2_multipart_observe(jsonb,uuid,uuid,text,text,text),
 public.tw_attachment_http_v2_multipart_unknown(jsonb,uuid,uuid,text),
 public.tw_attachment_http_v2_multipart_publish(uuid,uuid,jsonb,uuid,text,bigint,text,text),
 public.tw_attachment_http_v2_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer),
 public.tw_attachment_http_v2_multipart_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 public.tw_attachment_http_v2_multipart_discover(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer),
 public.tw_attachment_http_v2_receipt(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_api_login,tw_attachment_cleanup,tw_attachment_cleanup_login,tw_storage_v2_registry_owner;
GRANT EXECUTE ON FUNCTION tw_identity.storage_single_record_v2(uuid,uuid,text,text,text),
 tw_identity.storage_multipart_record_v2(uuid,uuid,text,text,text),
 tw_identity.storage_publish_single_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_identity.storage_publish_multipart_v2(uuid,uuid,uuid,text,bigint,text,text),
 tw_identity.storage_multipart_live_v2(uuid,uuid,uuid),
 tw_identity.storage_multipart_parts_v2(uuid),
 tw_identity.storage_multipart_work_v2(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_multipart_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb),
 tw_identity.storage_multipart_discover_v2(uuid,uuid,uuid,uuid,uuid,integer,integer),
 tw_identity.storage_receipt_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text) TO tw_attachment_http_owner;
GRANT EXECUTE ON FUNCTION tw_identity.record_attachment_stored(uuid,uuid,uuid,text),
 tw_identity.record_output_stored(uuid,uuid,uuid,text),
 tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text),
 tw_identity.service_commit_verified_output(uuid,uuid,uuid,uuid,integer,uuid,text,bigint,text,text) TO tw_attachment_http_owner;
GRANT UPDATE(published_at,publication_receipt) ON tw_identity.storage_attempts_v2 TO tw_attachment_http_owner;
ALTER POLICY storage_v2_transfer_attempt_update ON tw_identity.storage_attempts_v2
USING(recovery_frozen_at IS NULL AND cleaned_at IS NULL AND published_at IS NULL)
WITH CHECK(recovery_frozen_at IS NULL AND cleaned_at IS NULL);
GRANT SELECT(applicant_id,released_at,slot_id,expected_bytes,expected_sha256,expected_mime,expires_at) ON tw_identity.attachment_reservations TO tw_attachment_http_owner;
GRANT SELECT(expected_bytes,expected_sha256,expected_mime,expires_at) ON tw_identity.approval_output_reservations TO tw_attachment_http_owner;
GRANT SELECT(committed_at) ON tw_identity.attachment_transfer_attempts TO tw_attachment_http_owner;
-- UPDATE(id) needed for row locks; WITH CHECK(false) forbids writes.
GRANT UPDATE(id) ON tw_identity.attachment_reservations,tw_identity.approval_output_reservations TO tw_attachment_http_owner;
CREATE POLICY storage_v2_applicant_observation_lock ON tw_identity.attachment_reservations FOR UPDATE TO tw_attachment_http_owner
USING(EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m WHERE m->>'destinationId'=attachment_reservations.destination_id::text)) WITH CHECK(false);
CREATE POLICY storage_v2_output_observation_lock ON tw_identity.approval_output_reservations FOR UPDATE TO tw_attachment_http_owner
USING(EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb) m WHERE m->>'destinationId'=approval_output_reservations.destination_id::text)) WITH CHECK(false);
GRANT SELECT(id,reservation_id,committed_at) ON tw_identity.committed_attachments TO tw_attachment_http_owner;
CREATE POLICY storage_v2_receipt_read ON tw_identity.committed_attachments FOR SELECT TO tw_attachment_http_owner
USING(EXISTS(SELECT 1 FROM tw_identity.attachment_reservations r WHERE r.id=committed_attachments.reservation_id));
GRANT tw_attachment_http_owner TO postgres WITH INHERIT FALSE GRANTED BY postgres;
GRANT CREATE ON SCHEMA tw_attachment_http_private TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer) OWNER TO tw_attachment_http_owner;
ALTER FUNCTION tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text) OWNER TO tw_attachment_http_owner;
REVOKE CREATE ON SCHEMA tw_attachment_http_private FROM tw_attachment_http_owner;
REVOKE tw_attachment_http_owner FROM postgres GRANTED BY postgres RESTRICT;
DO $invariants$
DECLARE f record; o oid:=(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_http_owner'); installer oid:=(SELECT oid FROM pg_roles WHERE rolname='postgres');
BEGIN
 IF NOT ((SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid JOIN pg_catalog.pg_roles mm ON mm.oid=a.member JOIN pg_catalog.pg_roles gr ON gr.oid=a.grantor WHERE rr.rolname='tw_attachment_http_owner' AND mm.rolname='postgres' AND gr.rolname='supabase_admin' AND a.admin_option AND NOT a.inherit_option AND NOT a.set_option)=1 AND (SELECT count(*) FROM pg_catalog.pg_auth_members a JOIN pg_catalog.pg_roles rr ON rr.oid=a.roleid WHERE rr.rolname='tw_attachment_http_owner')=1) OR has_schema_privilege(o,'tw_attachment_http_private','CREATE') THEN RAISE EXCEPTION 'Unexpected owner membership';END IF;
 FOR f IN SELECT p.oid,p.proowner,p.prosecdef,p.proconfig,v.kind FROM (VALUES ('tw_identity.storage_single_record_v2(uuid,uuid,text,text,text)','internal'),
 ('tw_identity.storage_multipart_record_v2(uuid,uuid,text,text,text)','internal'),
 ('tw_identity.storage_publish_single_v2(uuid,uuid,uuid,text,bigint,text,text)','internal'),
 ('tw_identity.storage_publish_multipart_v2(uuid,uuid,uuid,text,bigint,text,text)','internal'),
 ('tw_identity.storage_multipart_live_v2(uuid,uuid,uuid)','internal'),
 ('tw_identity.storage_multipart_parts_v2(uuid)','internal'),
 ('tw_identity.storage_multipart_work_v2(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer)','internal'),
 ('tw_identity.storage_multipart_spend_v2(uuid,uuid,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb)','internal'),
 ('tw_identity.storage_multipart_discover_v2(uuid,uuid,uuid,uuid,uuid,integer,integer)','internal'),
 ('tw_identity.storage_receipt_v2(uuid,uuid,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)','internal'),
 ('tw_attachment_http_private.observe_single_v2(jsonb,uuid,uuid,text,text,text)','private'),
 ('tw_attachment_http_private.unknown_single_v2(jsonb,uuid,uuid,text)','private'),
 ('tw_attachment_http_private.publish_single_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text)','private'),
 ('tw_attachment_http_private.observe_multipart_v2(jsonb,uuid,uuid,text,text,text)','private'),
 ('tw_attachment_http_private.unknown_multipart_v2(jsonb,uuid,uuid,text)','private'),
 ('tw_attachment_http_private.publish_multipart_v2(uuid,uuid,jsonb,uuid,text,bigint,text,text)','private'),
 ('tw_attachment_http_private.multipart_work_v2(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer)','private'),
 ('tw_attachment_http_private.multipart_spend_v2(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb)','private'),
 ('tw_attachment_http_private.multipart_discover_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)','private'),
 ('tw_attachment_http_private.receipt_v2(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)','private'),
 ('public.tw_attachment_http_v2_observe_single(jsonb,uuid,uuid,text,text,text)','public'),
 ('public.tw_attachment_http_v2_unknown_single(jsonb,uuid,uuid,text)','public'),
 ('public.tw_attachment_http_v2_publish_single(uuid,uuid,jsonb,uuid,text,bigint,text,text)','public'),
 ('public.tw_attachment_http_v2_multipart_observe(jsonb,uuid,uuid,text,text,text)','public'),
 ('public.tw_attachment_http_v2_multipart_unknown(jsonb,uuid,uuid,text)','public'),
 ('public.tw_attachment_http_v2_multipart_publish(uuid,uuid,jsonb,uuid,text,bigint,text,text)','public'),
 ('public.tw_attachment_http_v2_multipart_work(uuid,uuid,jsonb,uuid,uuid,uuid,uuid,integer,integer)','public'),
 ('public.tw_attachment_http_v2_multipart_spend(uuid,uuid,jsonb,uuid,uuid,integer,text,text,integer,bigint,text,text,text,jsonb)','public'),
 ('public.tw_attachment_http_v2_multipart_discover(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer)','public'),
 ('public.tw_attachment_http_v2_receipt(uuid,uuid,jsonb,uuid,uuid,uuid,integer,integer,text,uuid,bigint,text)','public')) v(sig,kind) LEFT JOIN pg_proc p ON p.oid=to_regprocedure(v.sig)
 LOOP
 IF f.oid IS NULL OR f.proowner IS DISTINCT FROM (CASE WHEN f.kind='private' THEN o ELSE installer END)
 OR f.prosecdef IS DISTINCT FROM (f.kind='private') OR coalesce('search_path=""'=ANY(f.proconfig),false) IS NOT TRUE
 OR EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=f.oid AND a.grantee<>p.proowner AND NOT(f.kind='internal' AND a.grantee=o AND a.privilege_type='EXECUTE' AND NOT a.is_grantable))
 OR EXISTS(SELECT 1 FROM pg_roles rr WHERE rr.rolname IN ('anon','authenticated','service_role','authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_cleanup_owner') AND has_function_privilege(rr.oid,f.oid,'EXECUTE'))
 THEN RAISE EXCEPTION 'Unexpected v2 publication permissions';END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid='tw_identity.commit_verified_attachment(uuid,uuid,integer,uuid,text,bigint,text,text)'::regprocedure AND a.grantee NOT IN(installer,o,(SELECT oid FROM pg_roles WHERE rolname='tw_attachment_service')))
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempt_budget_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2) OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2) OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry)
 THEN RAISE EXCEPTION 'Publication must remain inactive';END IF;
END $invariants$;
