-- REVIEW CANDIDATE ONLY. Not applied to hosted DB.
-- Exact catalog baseline observed 2026-12-15; preserve existing 1..512 ASCII policy.
-- Historical migration sources intentionally unchanged. Separate authorization
-- and all closed admission gates required before any hosted application.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.storage_attempts_v2,tw_identity.multipart_upload_sessions IN ACCESS EXCLUSIVE MODE;
DO $baseline$
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres'
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Closed administrator review required' USING errcode='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.multipart_upload_sessions'::regclass AND conname='multipart_finished_generation' AND contype='c' AND pg_get_constraintdef(oid)='CHECK (((finished_generation IS NULL) OR ((state = ''finalize_pending''::text) AND (finished_generation = provider_file_id) AND (finished_generation ~ ''^[A-Za-z0-9._-]{1,512}$''::text))))') THEN RAISE EXCEPTION 'Constraint baseline mismatch: multipart_finished_generation'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.multipart_upload_sessions'::regclass AND conname='multipart_upload_sessions_provider_file_id_check' AND contype='c' AND pg_get_constraintdef(oid)='CHECK ((provider_file_id ~ ''^[A-Za-z0-9._-]{1,512}$''::text))') THEN RAISE EXCEPTION 'Constraint baseline mismatch: multipart_upload_sessions_provider_file_id_check'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.storage_attempts_v2'::regclass AND conname='storage_attempts_v2_generation_check' AND contype='c' AND pg_get_constraintdef(oid)='CHECK ((generation ~ ''^[A-Za-z0-9._-]{1,512}$''::text))') THEN RAISE EXCEPTION 'Constraint baseline mismatch: storage_attempts_v2_generation_check'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.storage_attempts_v2'::regclass AND conname='storage_attempts_v2_provider_session_check' AND contype='c' AND pg_get_constraintdef(oid)='CHECK ((provider_session ~ ''^[A-Za-z0-9._-]{1,512}$''::text))') THEN RAISE EXCEPTION 'Constraint baseline mismatch: storage_attempts_v2_provider_session_check'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='tw_attachment_http_private' AND p.proname='recovery_observe_v2' AND pg_get_function_identity_arguments(p.oid)='p_job uuid, p_operator uuid, p_session uuid, p_assertion uuid, p_manifest jsonb, p_operation uuid, p_intent text, p_provider text, p_digest text' AND md5(pg_get_functiondef(p.oid))='c070d237a7e273be8a3ec1bfb0f1ed54') THEN RAISE EXCEPTION 'Function baseline mismatch: recovery_observe_v2'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='tw_identity' AND p.proname='multipart_record_evidence' AND pg_get_function_identity_arguments(p.oid)='p_session uuid, p_attempt uuid, p_object uuid, p_destination uuid, p_fingerprint text, p_mode text, p_kind text, p_provider text, p_part_attempt uuid, p_number integer, p_bytes bigint, p_sha1 text, p_sha256 text' AND md5(pg_get_functiondef(p.oid))='95129a91c5f285dddf57a9a4b820ff1c') THEN RAISE EXCEPTION 'Function baseline mismatch: multipart_record_evidence'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='tw_identity' AND p.proname='multipart_record_started' AND pg_get_function_identity_arguments(p.oid)='p_session uuid, p_provider_id text' AND md5(pg_get_functiondef(p.oid))='bf8434d277e0ee583f9b61c8198a31a3') THEN RAISE EXCEPTION 'Function baseline mismatch: multipart_record_started'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='tw_identity' AND p.proname='storage_observe_v2' AND pg_get_function_identity_arguments(p.oid)='p_attempt uuid, p_operation uuid, p_intent text, p_result text, p_provider text' AND md5(pg_get_functiondef(p.oid))='5cd832bf711b7729efa9bc46bc14b2ea') THEN RAISE EXCEPTION 'Function baseline mismatch: storage_observe_v2'; END IF;
END $baseline$;
ALTER TABLE tw_identity.multipart_upload_sessions DROP CONSTRAINT multipart_finished_generation, ADD CONSTRAINT multipart_finished_generation CHECK (((finished_generation IS NULL) OR ((state = 'finalize_pending'::text) AND (finished_generation = provider_file_id) AND ((length(finished_generation) BETWEEN 1 AND 512 AND finished_generation !~ '[^A-Za-z0-9._-]')))));
ALTER TABLE tw_identity.multipart_upload_sessions DROP CONSTRAINT multipart_upload_sessions_provider_file_id_check, ADD CONSTRAINT multipart_upload_sessions_provider_file_id_check CHECK (((length(provider_file_id) BETWEEN 1 AND 512 AND provider_file_id !~ '[^A-Za-z0-9._-]')));
ALTER TABLE tw_identity.storage_attempts_v2 DROP CONSTRAINT storage_attempts_v2_generation_check, ADD CONSTRAINT storage_attempts_v2_generation_check CHECK (((length(generation) BETWEEN 1 AND 512 AND generation !~ '[^A-Za-z0-9._-]')));
ALTER TABLE tw_identity.storage_attempts_v2 DROP CONSTRAINT storage_attempts_v2_provider_session_check, ADD CONSTRAINT storage_attempts_v2_provider_session_check CHECK (((length(provider_session) BETWEEN 1 AND 512 AND provider_session !~ '[^A-Za-z0-9._-]')));
-- CREATE OR REPLACE preserves the existing identities, owners and ACLs.
CREATE OR REPLACE FUNCTION tw_attachment_http_private.recovery_observe_v2(p_job uuid, p_operator uuid, p_session uuid, p_assertion uuid, p_manifest jsonb, p_operation uuid, p_intent text, p_provider text, p_digest text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE j tw_identity.storage_recovery_jobs_v2%rowtype; a tw_identity.storage_attempts_v2%rowtype; d tw_identity.storage_dispatch_v2%rowtype;
BEGIN
 j:=tw_attachment_http_private.inspection_job_v2(p_job,p_operator,p_session,p_assertion,p_manifest,false);
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=j.attempt_id;
 SELECT * INTO STRICT d FROM tw_identity.storage_dispatch_v2 WHERE operation_id=j.operation_id AND attempt_id=a.attempt_id AND state IN ('spent','unknown');
 IF p_operation IS DISTINCT FROM d.operation_id OR p_intent IS DISTINCT FROM d.intent_digest
 OR p_provider IS NULL OR (length(p_provider) NOT BETWEEN 1 AND 512 OR p_provider ~ '[^A-Za-z0-9._-]') OR p_digest IS NULL OR p_digest !~ '^[a-f0-9]{64}$'
 OR (d.action IN ('part','finish') AND p_provider IS DISTINCT FROM a.provider_session)
 THEN RAISE EXCEPTION 'Inspection evidence conflict' USING errcode='40001';END IF;
 UPDATE tw_identity.storage_recovery_jobs_v2 SET evidence=jsonb_build_object('kind','positive-observation','providerId',p_provider,'operationId',p_operation,'intentDigest',p_intent,'evidenceDigest',p_digest),completed_at=clock_timestamp() WHERE job_id=p_job AND completed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Inspection completion denied';END IF;RETURN true;
END $function$;

CREATE OR REPLACE FUNCTION tw_identity.multipart_record_evidence(p_session uuid, p_attempt uuid, p_object uuid, p_destination uuid, p_fingerprint text, p_mode text, p_kind text, p_provider text, p_part_attempt uuid, p_number integer, p_bytes bigint, p_sha1 text, p_sha256 text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s tw_identity.multipart_upload_sessions%rowtype;p tw_identity.multipart_upload_parts%rowtype;
begin
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.transfer_attempt_id is distinct from p_attempt or s.object_id is distinct from p_object or s.destination_id is distinct from p_destination or s.binding_fingerprint is distinct from p_fingerprint or s.binding_mode is distinct from p_mode
 or p_provider is null or (length(p_provider) NOT BETWEEN 1 AND 512 OR p_provider ~ '[^A-Za-z0-9._-]') then raise exception 'Multipart evidence mismatch' using errcode='42501';end if;
 if p_kind='start' then
  perform tw_identity.multipart_record_started(s.id,p_provider);
 elsif p_kind='part' then
  select * into p from tw_identity.multipart_upload_parts where session_id=s.id and part_number=p_number;
  if not found or p.sha256 is distinct from p_sha256 then raise exception 'Multipart part evidence mismatch' using errcode='42501';end if;
  perform tw_identity.multipart_confirm_part(s.id,p_part_attempt,p_provider,p_number,p_bytes,p_sha1);
 elsif p_kind='finish' then
  if s.state<>'finalize_pending' or s.provider_file_id is distinct from p_provider or s.expected_bytes is distinct from p_bytes or s.expected_sha256 is distinct from p_sha256
   then raise exception 'Multipart finish evidence mismatch' using errcode='42501';end if;
  update tw_identity.multipart_upload_sessions set finished_generation=p_provider where id=s.id and finished_generation is null;
 else raise exception 'Invalid evidence kind' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session;
 return tw_identity.multipart_progress(s);
end $function$;

CREATE OR REPLACE FUNCTION tw_identity.multipart_record_started(p_session uuid, p_provider_id text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s tw_identity.multipart_upload_sessions%rowtype;
begin
 if p_provider_id is null or (length(p_provider_id) NOT BETWEEN 1 AND 512 OR p_provider_id ~ '[^A-Za-z0-9._-]') then raise exception 'Invalid provider evidence' using errcode='22023';end if;
 select * into strict s from tw_identity.multipart_upload_sessions where id=p_session for update;
 if s.provider_file_id is not null then
  if s.provider_file_id<>p_provider_id then raise exception 'Provider identity changed' using errcode='40001';end if;
  return;
 end if;
 if s.state<>'start_pending' then raise exception 'Invalid multipart state' using errcode='40001';end if;
 update tw_identity.multipart_upload_sessions set provider_file_id=p_provider_id,state='uploading' where id=p_session;
end $function$;

CREATE OR REPLACE FUNCTION tw_identity.storage_observe_v2(p_attempt uuid, p_operation uuid, p_intent text, p_result text, p_provider text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare a tw_identity.storage_attempts_v2%rowtype;
 d tw_identity.storage_dispatch_v2%rowtype;
begin
 perform tw_identity.storage_lock_budget_v2();
 select * into strict a from tw_identity.storage_attempts_v2 where attempt_id=p_attempt for update;
 select * into strict d from tw_identity.storage_dispatch_v2 where attempt_id=p_attempt and operation_id=p_operation for update;
 if d.intent_digest is distinct from p_intent or p_result is null or p_result !~ '^[0-9a-f]{64}$' then
  raise exception 'Observation conflict' using errcode='40001';
 end if;
 if d.state='acknowledged' then
  if d.result_digest is distinct from p_result or
    (case when d.action='put' then a.generation else a.provider_session end) is distinct from p_provider then
   raise exception 'Observation conflict' using errcode='40001';
  end if;
  return false;
 end if;
 if a.recovery_frozen_at is not null or a.published_at is not null or a.cleaned_at is not null or a.phase<>'executing' or d.state<>'spent' or p_provider is null or (length(p_provider) NOT BETWEEN 1 AND 512 OR p_provider ~ '[^A-Za-z0-9._-]') then
  raise exception 'Observation unavailable' using errcode='40001';
 end if;
 if d.action='put' then
  update tw_identity.storage_attempts_v2 set phase='stored',generation=p_provider where attempt_id=p_attempt;
 elsif d.action='start' then
  if a.provider_session is not null then raise exception 'Provider session conflict' using errcode='40001';end if;
  update tw_identity.storage_attempts_v2 set provider_session=p_provider where attempt_id=p_attempt;
 elsif d.action in ('part','finish') then
  if a.provider_session is distinct from p_provider then raise exception 'Provider session conflict' using errcode='40001';end if;
  if d.action='finish' then
   update tw_identity.storage_attempts_v2 set phase='stored',generation=p_provider where attempt_id=p_attempt;
  end if;
 else raise exception 'Observation unavailable' using errcode='40001';
 end if;
 update tw_identity.storage_dispatch_v2 set state='acknowledged',observed_at=clock_timestamp(),result_digest=p_result where operation_id=p_operation;
 return true;
end $function$;
COMMIT;
