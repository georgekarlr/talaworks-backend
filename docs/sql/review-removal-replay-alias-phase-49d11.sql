-- REVIEW ONLY: exact definition for disposable SQL regression extraction.
-- Not a migration or permission to execute against hosted data. Preserve 13D20F.
-- Only replay-query aliases differ; all authorization, locking, evidence and ACL policy remain unchanged.
CREATE OR REPLACE FUNCTION tw_identity.record_committed_draft_removal_v3(p_job uuid,p_dispatch uuid,p_digest text,p_observed boolean)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $finish$
DECLARE j tw_identity.storage_removal_jobs_v3%rowtype;a tw_identity.storage_attempts_v2%rowtype;r tw_identity.attachment_reservations%rowtype;stamp timestamptz;expected text;
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' OR p_job IS NULL OR p_dispatch IS NULL OR p_observed IS NULL
 OR (p_observed AND (p_digest IS NULL OR p_digest!~'^[a-f0-9]{64}$')) OR (NOT p_observed AND p_digest IS NOT NULL)
 THEN RAISE EXCEPTION 'Invalid administrative observation' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.storage_removal_jobs_v3 WHERE job_id=p_job;
 IF j.dispatch_id IS DISTINCT FROM p_dispatch THEN RAISE EXCEPTION 'Removal dispatch mismatch' USING errcode='42501';END IF;
 -- An acknowledged retry only returns the already committed result; it
 -- cannot issue another provider request or release the charge twice.
 IF j.state='observed' AND p_observed AND j.observation_digest=p_digest THEN
  IF EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 stored_attempt JOIN tw_identity.attachment_reservations stored_reservation ON stored_reservation.id=stored_attempt.applicant_reservation_id
    WHERE stored_attempt.attempt_id=j.attempt_id AND stored_reservation.id=j.reservation_id AND stored_attempt.cleaned_at=j.observed_at AND stored_reservation.released_at=j.observed_at AND stored_reservation.release_reason='verified_absent' AND stored_reservation.cleanup_key=j.job_id) THEN RETURN;END IF;
  RAISE EXCEPTION 'Removal receipt inconsistent' USING errcode='40001';
 END IF;
 IF j.state='unknown' AND NOT p_observed THEN RETURN;END IF;
 IF j.state<>'spent' THEN RAISE EXCEPTION 'Removal observation unavailable' USING errcode='40001';END IF;
 IF NOT p_observed THEN
  UPDATE tw_identity.storage_removal_jobs_v3 SET state='unknown' WHERE job_id=p_job AND dispatch_id=p_dispatch AND state='spent';
  IF NOT FOUND THEN RAISE EXCEPTION 'Removal observation conflict' USING errcode='40001';END IF;
  RETURN;
 END IF;
 a:=tw_identity.removal_target_v3(j.reservation_id,true);
 SELECT * INTO STRICT j FROM tw_identity.storage_removal_jobs_v3 WHERE job_id=p_job FOR UPDATE;
 SELECT * INTO STRICT r FROM tw_identity.attachment_reservations WHERE id=j.reservation_id FOR UPDATE;
 expected:=tw_identity.removal_observation_digest_v3(j.job_id,j.dispatch_id,a.attempt_id,a.destination_id,a.fingerprint,a.object_id,a.generation,a.expected_bytes);
 IF j.state<>'spent' OR j.dispatch_id IS DISTINCT FROM p_dispatch OR a.attempt_id<>j.attempt_id OR r.org_id<>j.org_id OR r.cleanup_key IS DISTINCT FROM j.job_id OR p_digest IS DISTINCT FROM expected
 THEN RAISE EXCEPTION 'Removal evidence mismatch' USING errcode='40001';END IF;
 stamp:=clock_timestamp();
 UPDATE tw_identity.storage_removal_jobs_v3 SET state='observed',observation_digest=p_digest,observed_at=stamp WHERE job_id=p_job AND state='spent';
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal observation conflict' USING errcode='40001';END IF;
 UPDATE tw_identity.storage_attempts_v2 SET recovery_frozen_at=stamp,cleaned_at=stamp WHERE attempt_id=a.attempt_id AND cleaned_at IS NULL AND recovery_frozen_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal attempt conflict' USING errcode='40001';END IF;
 UPDATE tw_identity.attachment_reservations SET released_at=stamp,release_reason='verified_absent' WHERE id=r.id AND released_at IS NULL AND cleanup_key=j.job_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal reservation conflict' USING errcode='40001';END IF;
 UPDATE tw_identity.data_submissions SET revision=revision+1,updated_at=stamp WHERE id=r.submission_id AND status='draft';
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal draft conflict' USING errcode='40001';END IF;
 INSERT INTO tw_identity.audit(actor_id,org_id,event,target_id) VALUES(j.requester_id,j.org_id,'attachment_cleanup_completed',r.submission_id);
END $finish$;
