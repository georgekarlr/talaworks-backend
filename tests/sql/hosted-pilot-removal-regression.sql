-- Disposable continuation of actual applicant publication. Never run on
-- hosted data. No network, object deletion, provider evidence or operational
-- grant. Role identities and evidence below are synthetic test inputs.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticator')
 OR (SELECT count(*) FROM tw_identity.storage_attempts_v2 WHERE published_at IS NOT NULL AND cleaned_at IS NULL)<>1
 THEN RAISE EXCEPTION 'Expected private publication checkpoint'; END IF;
END $guard$;
CREATE ROLE authenticator NOLOGIN NOINHERIT;
GRANT authenticated TO authenticator;
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;
-- Only the legacy exclusion lookup is needed here; the compatibility
-- fixture already verified the actual legacy tables and rolled them back.
CREATE TABLE tw_identity.multipart_upload_sessions(object_id uuid,applicant_reservation_id uuid);
ALTER TABLE tw_identity.multipart_upload_sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_identity.multipart_upload_sessions FROM PUBLIC,anon,authenticated;
\i :removal_functions
-- Preserve the production guard's definer identity inside the fixture.
ALTER FUNCTION tw_identity.storage_guard_attempt_v2() OWNER TO postgres;
ALTER FUNCTION tw_identity.storage_retain_attempt_charge_v2() OWNER TO postgres;
ALTER FUNCTION tw_identity.request_committed_draft_removal_v3(uuid,uuid,integer,boolean) OWNER TO postgres;
ALTER FUNCTION tw_identity.approve_committed_draft_removal_v3(uuid,boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION tw_identity.guard_storage_removal_job_v3(),tw_identity.request_committed_draft_removal_v3(uuid,uuid,integer,boolean),tw_identity.approve_committed_draft_removal_v3(uuid,boolean),tw_identity.spend_committed_draft_removal_v3(uuid,text),tw_identity.removal_observation_digest_v3(uuid,uuid,uuid,uuid,text,uuid,text,bigint),tw_identity.removal_attempt_finalization_allowed_v3(tw_identity.storage_attempts_v2,tw_identity.storage_attempts_v2),tw_identity.removal_reservation_finalization_allowed_v3(uuid,jsonb,jsonb),tw_identity.storage_guard_attempt_v2(),tw_identity.storage_retain_attempt_charge_v2(),tw_identity.removal_target_v3(uuid,boolean),tw_identity.record_committed_draft_removal_v3(uuid,uuid,text,boolean) FROM PUBLIC,anon,authenticated;
CREATE TRIGGER removal_history_v3 BEFORE UPDATE OR DELETE ON tw_identity.storage_removal_jobs_v3 FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_storage_removal_job_v3();
CREATE TRIGGER storage_guard_attempt_v2 BEFORE INSERT OR UPDATE ON tw_identity.storage_attempts_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_guard_attempt_v2();
CREATE TRIGGER storage_retain_attempt_charge_v2 BEFORE UPDATE OR DELETE ON tw_identity.attachment_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_retain_attempt_charge_v2();
-- Explicitly local access to the closed request/approval routines for
-- exercising their intended authenticator/authenticated session boundary.
-- The actual hosted candidate grants neither routine to authenticated.
GRANT EXECUTE ON FUNCTION tw_identity.request_committed_draft_removal_v3(uuid,uuid,integer,boolean),tw_identity.approve_committed_draft_removal_v3(uuid,boolean) TO authenticated;
DO $prepare$
DECLARE a tw_identity.storage_attempts_v2%rowtype; s tw_identity.data_submissions%rowtype;
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE published_at IS NOT NULL AND cleaned_at IS NULL;
 SELECT * INTO STRICT s FROM tw_identity.data_submissions WHERE id=a.submission_id;
 PERFORM set_config('pilot.removal_res',a.applicant_reservation_id::text,true);
 PERFORM set_config('pilot.removal_submission',s.id::text,true);
 PERFORM set_config('pilot.removal_revision',s.revision::text,true);
 PERFORM set_config('pilot.removal_attempt',a.attempt_id::text,true);
 PERFORM set_config('pilot.removal_org',s.org_id::text,true);
 BEGIN
  UPDATE tw_identity.attachment_reservations SET released_at=clock_timestamp(),release_reason='verified_absent' WHERE id=a.applicant_reservation_id;
  RAISE EXCEPTION 'direct release accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Attempted reservation capacity retained' THEN RAISE; END IF;
 END;
 BEGIN
  UPDATE tw_identity.storage_attempts_v2 SET recovery_frozen_at=clock_timestamp(),cleaned_at=clock_timestamp() WHERE attempt_id=a.attempt_id;
  RAISE EXCEPTION 'direct cleanup accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Attempt history immutable' THEN RAISE; END IF;
 END;
 -- Same real target routine denies a legacy ledger collision.
 BEGIN
  INSERT INTO tw_identity.multipart_upload_sessions VALUES(a.object_id,a.applicant_reservation_id);
  PERFORM tw_identity.removal_target_v3(a.applicant_reservation_id,false);
  RAISE EXCEPTION 'legacy target accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Removal target not confirmed' THEN RAISE; END IF;
 END;
END $prepare$;
SET LOCAL SESSION AUTHORIZATION authenticator;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"49800000-0000-4000-8000-000000000002","session_id":"49900000-0000-4000-8000-000000000002"}',true);
DO $request$
DECLARE r uuid:=current_setting('pilot.removal_res')::uuid; s uuid:=current_setting('pilot.removal_submission')::uuid; rev int:=current_setting('pilot.removal_revision')::int; j uuid;
BEGIN
 BEGIN
  PERFORM tw_identity.request_committed_draft_removal_v3(s,r,rev,false);
  RAISE EXCEPTION 'unconfirmed request accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 BEGIN
  PERFORM tw_identity.request_committed_draft_removal_v3(s,r,rev-1,true);
  RAISE EXCEPTION 'stale request accepted';
 EXCEPTION WHEN serialization_failure THEN NULL;
 END;
 j:=tw_identity.request_committed_draft_removal_v3(s,r,rev,true);
 PERFORM set_config('pilot.removal_job',j::text,true);
 BEGIN
  PERFORM tw_identity.approve_committed_draft_removal_v3(j,true);
  RAISE EXCEPTION 'self approval accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Independent owner approval required' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.spend_committed_draft_removal_v3(j,'fixture');
  RAISE EXCEPTION 'user spend accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $request$;
SELECT set_config('request.jwt.claims','{"sub":"49800000-0000-4000-8000-000000000003","session_id":"49900000-0000-4000-8000-000000000003"}',true);
DO $foreign$
BEGIN
 BEGIN
  PERFORM tw_identity.approve_committed_draft_removal_v3(current_setting('pilot.removal_job')::uuid,true);
  RAISE EXCEPTION 'foreign approval accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Independent owner approval required' THEN RAISE; END IF;
 END;
END $foreign$;
SELECT set_config('request.jwt.claims','{"sub":"49800000-0000-4000-8000-000000000001","session_id":"49900000-0000-4000-8000-000000000001"}',true);
DO $approve$
DECLARE j uuid:=current_setting('pilot.removal_job')::uuid;
BEGIN
 IF tw_identity.approve_committed_draft_removal_v3(j,true) IS DISTINCT FROM j THEN RAISE EXCEPTION 'owner approval mismatch'; END IF;
 BEGIN
  PERFORM tw_identity.approve_committed_draft_removal_v3(j,true);
  RAISE EXCEPTION 'repeated approval accepted';
 EXCEPTION WHEN serialization_failure THEN NULL;
 END;
END $approve$;
RESET ROLE;
RESET SESSION AUTHORIZATION;
REVOKE EXECUTE ON FUNCTION tw_identity.request_committed_draft_removal_v3(uuid,uuid,integer,boolean),tw_identity.approve_committed_draft_removal_v3(uuid,boolean) FROM authenticated;
DO $nonadmin$
BEGIN
 BEGIN
  PERFORM tw_identity.spend_committed_draft_removal_v3(current_setting('pilot.removal_job')::uuid,'fixture');
  RAISE EXCEPTION 'nonpostgres spend accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Removal administrator required' THEN RAISE; END IF;
 END;
END $nonadmin$;
SET LOCAL SESSION AUTHORIZATION postgres;
DO $finish$
DECLARE j uuid:=current_setting('pilot.removal_job')::uuid; res uuid:=current_setting('pilot.removal_res')::uuid;
 org uuid:=current_setting('pilot.removal_org')::uuid; a tw_identity.storage_attempts_v2%rowtype;
 op uuid; v jsonb; digest text; u bigint; h bigint; revision_before int; prior_receipt jsonb; original_bytes bigint;
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=current_setting('pilot.removal_attempt')::uuid;
 prior_receipt:=a.publication_receipt;
 SELECT expected_bytes INTO STRICT original_bytes FROM tw_identity.attachment_reservations WHERE id=res;
 SELECT revision INTO STRICT revision_before FROM tw_identity.data_submissions WHERE id=a.submission_id;
 IF revision_before IS DISTINCT FROM current_setting('pilot.removal_revision')::int+1 THEN RAISE EXCEPTION 'request revision mismatch'; END IF;
 v:=tw_identity.spend_committed_draft_removal_v3(j,'synthetic-exclusive-writer-review');
 op:=(v->>'dispatchId')::uuid;
 IF v->>'attemptId' IS DISTINCT FROM a.attempt_id::text OR v->>'generation' IS DISTINCT FROM a.generation OR v->>'objectId' IS DISTINCT FROM a.object_id::text THEN RAISE EXCEPTION 'dispatch scope mismatch'; END IF;
 BEGIN
  PERFORM tw_identity.spend_committed_draft_removal_v3(j,'synthetic-exclusive-writer-review');
  RAISE EXCEPTION 'duplicate spend accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 digest:=tw_identity.removal_observation_digest_v3(j,op,a.attempt_id,a.destination_id,a.fingerprint,a.object_id,a.generation,a.expected_bytes);
 -- Test the unknown terminal outcome in a nested rollback-only branch.
 -- No synthetic uncertainty is ever overwritten with success.
 BEGIN
  PERFORM tw_identity.record_committed_draft_removal_v3(j,op,NULL,false);
  PERFORM tw_identity.record_committed_draft_removal_v3(j,op,NULL,false);
  IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_removal_jobs_v3 WHERE job_id=j AND state='unknown')
  OR NOT EXISTS(SELECT 1 FROM tw_identity.attachment_reservations WHERE id=res AND released_at IS NULL AND expected_bytes=original_bytes)
  OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 WHERE attempt_id=a.attempt_id AND cleaned_at IS NOT NULL)
  THEN RAISE EXCEPTION 'unknown result released capacity'; END IF;
  BEGIN
   PERFORM tw_identity.record_committed_draft_removal_v3(j,op,digest,true);
   RAISE EXCEPTION 'unknown outcome promoted to success';
  EXCEPTION WHEN serialization_failure THEN NULL;
  END;
  RAISE EXCEPTION 'rollback unknown test branch' USING ERRCODE='P4901';
 EXCEPTION WHEN SQLSTATE 'P4901' THEN NULL;
 END;
 BEGIN
  PERFORM tw_identity.record_committed_draft_removal_v3(j,op,repeat('0',64),true);
  RAISE EXCEPTION 'wrong digest accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Removal evidence mismatch' THEN RAISE; END IF;
 END;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_removal_jobs_v3 WHERE job_id=j AND state='spent')
 OR NOT EXISTS(SELECT 1 FROM tw_identity.attachment_reservations WHERE id=res AND released_at IS NULL) THEN RAISE EXCEPTION 'invalid evidence changed removal state'; END IF;
 -- Matching synthetic digest exercises SQL atomicity, not provider absence.
 PERFORM tw_identity.record_committed_draft_removal_v3(j,op,digest,true);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_removal_jobs_v3 x JOIN tw_identity.storage_attempts_v2 t USING(attempt_id)
 JOIN tw_identity.attachment_reservations r ON r.id=x.reservation_id
 WHERE x.job_id=j AND x.state='observed' AND x.observation_digest=digest AND r.released_at=x.observed_at AND t.cleaned_at=x.observed_at
 AND t.recovery_frozen_at=x.observed_at AND r.release_reason='verified_absent' AND r.cleanup_key=j AND t.publication_receipt=prior_receipt AND r.expected_bytes=original_bytes)
 OR (SELECT revision FROM tw_identity.data_submissions WHERE id=a.submission_id) IS DISTINCT FROM revision_before+1
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id) IS DISTINCT FROM 0::bigint
 THEN RAISE EXCEPTION 'atomic finalization mismatch'; END IF;
 SELECT used_bytes,reserved_bytes INTO STRICT u,h FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
 PERFORM tw_identity.record_committed_draft_removal_v3(j,op,digest,true);
 -- A matching acknowledgement is idempotent, but an altered replay is not.
 BEGIN
  PERFORM tw_identity.record_committed_draft_removal_v3(j,op,repeat('0',64),true);
  RAISE EXCEPTION 'conflicting observed replay accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Removal observation unavailable' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.record_committed_draft_removal_v3(j,gen_random_uuid(),digest,true);
  RAISE EXCEPTION 'foreign dispatch replay accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Removal dispatch mismatch' THEN RAISE; END IF;
 END;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=u AND reserved_bytes=h)
 OR (SELECT revision FROM tw_identity.data_submissions WHERE id=a.submission_id) IS DISTINCT FROM revision_before+1
 OR (SELECT count(*) FROM tw_identity.committed_attachments WHERE reservation_id=res)<>1 THEN RAISE EXCEPTION 'finalization replay changed charge or receipt'; END IF;
 PERFORM pg_temp.assert_storage_meter(org);
 RAISE NOTICE 'PASS actual authorized removal: distinct approval, one-use dispatch, unknown retention, exact finalization, replay and independent accounting';
END $finish$;
RESET SESSION AUTHORIZATION;
