-- 13D20E: private, inactive removal authorization and one-use dispatch.
-- No provider operation, new credentials, activation or charge release.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='45s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Inactive storage required';END IF;
END $guard$;
CREATE TABLE tw_identity.storage_removal_jobs_v3(
 job_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 attempt_id uuid NOT NULL UNIQUE REFERENCES tw_identity.storage_attempts_v2(attempt_id),
 reservation_id uuid NOT NULL UNIQUE REFERENCES tw_identity.attachment_reservations(id),
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 requester_id uuid NOT NULL REFERENCES tw_identity.principals(id),
 request_revision integer NOT NULL CHECK(request_revision>0),
 requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 approved_by uuid REFERENCES tw_identity.principals(id),
 approved_at timestamptz,
 approval_expires_at timestamptz,
 dispatch_id uuid UNIQUE,
 spent_at timestamptz,
 writer_assurance_ref text CHECK(writer_assurance_ref~'^[A-Za-z0-9._:-]{1,160}$'),
 observation_digest text CHECK(observation_digest~'^[a-f0-9]{64}$'),
 observed_at timestamptz,
 state text NOT NULL DEFAULT 'requested' CHECK(state IN ('requested','approved','spent','unknown','observed')),
 CHECK(approved_by IS NULL OR approved_by<>requester_id),
 CHECK((approved_by IS NULL)=(approved_at IS NULL) AND (approved_at IS NULL)=(approval_expires_at IS NULL)),
 CHECK(approval_expires_at IS NULL OR approval_expires_at>approved_at),
 CHECK((dispatch_id IS NULL)=(spent_at IS NULL) AND (spent_at IS NULL)=(writer_assurance_ref IS NULL)),
 CHECK((observation_digest IS NULL)=(observed_at IS NULL)),
 CHECK(
 (state='requested' AND approved_at IS NULL AND spent_at IS NULL AND observed_at IS NULL) OR
 (state='approved' AND approved_at IS NOT NULL AND spent_at IS NULL AND observed_at IS NULL) OR
 (state IN ('spent','unknown') AND approved_at IS NOT NULL AND spent_at IS NOT NULL AND observed_at IS NULL) OR
 (state='observed' AND approved_at IS NOT NULL AND spent_at IS NOT NULL AND observed_at IS NOT NULL)
 )
);
ALTER TABLE tw_identity.storage_removal_jobs_v3 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.storage_removal_jobs_v3 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE FUNCTION tw_identity.guard_storage_removal_job_v3()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF TG_OP<>'UPDATE' THEN RAISE EXCEPTION 'Removal history immutable' USING errcode='42501';END IF;
 IF (NEW.job_id,NEW.attempt_id,NEW.reservation_id,NEW.org_id,NEW.requester_id,NEW.request_revision,NEW.requested_at)
 IS DISTINCT FROM (OLD.job_id,OLD.attempt_id,OLD.reservation_id,OLD.org_id,OLD.requester_id,OLD.request_revision,OLD.requested_at)
 OR NOT ((OLD.state='requested' AND NEW.state='approved') OR (OLD.state='approved' AND NEW.state='spent') OR (OLD.state='spent' AND NEW.state IN ('unknown','observed')))
 OR (OLD.approved_at IS NOT NULL AND (NEW.approved_by,NEW.approved_at,NEW.approval_expires_at) IS DISTINCT FROM (OLD.approved_by,OLD.approved_at,OLD.approval_expires_at))
 OR (OLD.spent_at IS NOT NULL AND (NEW.dispatch_id,NEW.spent_at,NEW.writer_assurance_ref) IS DISTINCT FROM (OLD.dispatch_id,OLD.spent_at,OLD.writer_assurance_ref))
 THEN RAISE EXCEPTION 'Removal transition denied' USING errcode='40001';END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER removal_history_v3 BEFORE UPDATE OR DELETE ON tw_identity.storage_removal_jobs_v3 FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_storage_removal_job_v3();
CREATE TRIGGER removal_no_truncate_v3 BEFORE TRUNCATE ON tw_identity.storage_removal_jobs_v3 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();

-- Fixed private lookup: only a published, committed canonical applicant
-- file in a still-unsubmitted draft, with every dispatch acknowledged.
-- The shared budget lock precedes organization/group/draft/destination locks.
-- This excludes legacy multipart, uncertain, submitted and released outputs.
CREATE FUNCTION tw_identity.removal_target_v3(p_res uuid,p_pending boolean)
RETURNS tw_identity.storage_attempts_v2 LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $f$
DECLARE r tw_identity.attachment_reservations%rowtype;s tw_identity.data_submissions%rowtype;a tw_identity.storage_attempts_v2%rowtype;
BEGIN
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT r FROM tw_identity.attachment_reservations WHERE id=p_res;
 PERFORM 1 FROM tw_identity.organizations WHERE id=r.org_id AND status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.groups WHERE org_id=r.org_id AND id=r.group_id FOR UPDATE;
 SELECT * INTO STRICT s FROM tw_identity.data_submissions WHERE id=r.submission_id AND org_id=r.org_id AND group_id=r.group_id AND applicant_id=r.applicant_id AND status='draft' FOR UPDATE;
 PERFORM 1 FROM tw_identity.attachment_destinations WHERE id=r.destination_id AND org_id=r.org_id AND group_id=r.group_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal unavailable' USING errcode='42501';END IF;
 SELECT * INTO STRICT r FROM tw_identity.attachment_reservations WHERE id=p_res FOR UPDATE;
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE applicant_reservation_id=r.id FOR UPDATE;
 IF r.released_at IS NOT NULL OR (p_pending IS DISTINCT FROM (r.cleanup_requested_at IS NOT NULL))
 OR a.submission_id<>r.submission_id OR a.actor_id<>r.applicant_id OR a.destination_id<>r.destination_id OR a.object_id<>r.object_id
 OR a.phase<>'stored' OR a.published_at IS NULL OR a.generation IS NULL OR a.recovery_frozen_at IS NOT NULL OR a.cleaned_at IS NOT NULL
 OR (a.expected_bytes,a.expected_sha256,a.expected_mime) IS DISTINCT FROM (r.expected_bytes,r.expected_sha256,r.expected_mime)
 OR NOT tw_identity.physical_binding_matches(a.destination_id,a.mode,a.fingerprint)
 OR EXISTS(SELECT 1 FROM tw_identity.multipart_upload_sessions m WHERE m.object_id=a.object_id OR m.applicant_reservation_id=r.id)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.attachment_transfer_attempts t JOIN tw_identity.committed_attachments c ON c.reservation_id=t.reservation_id WHERE t.reservation_id=r.id AND t.attempt_id=a.attempt_id AND t.state='committed' AND t.generation=a.generation AND c.id::text=a.publication_receipt->>'attachmentId')
 OR (SELECT count(*) FROM tw_identity.storage_dispatch_v2 d WHERE d.attempt_id=a.attempt_id)<>(CASE WHEN a.transfer_kind='single' THEN 1 ELSE a.part_count+2 END)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2 d WHERE d.attempt_id=a.attempt_id AND (d.state<>'acknowledged' OR d.result_digest IS NULL))
 THEN RAISE EXCEPTION 'Removal target not confirmed' USING errcode='40001';END IF;
 RETURN a;
END $f$;

-- Closed user-session request and distinct active organization owner approval.
-- Not connected to the existing cancellation endpoint. No authenticated grant.
CREATE FUNCTION tw_identity.request_committed_draft_removal_v3(p_submission uuid,p_res uuid,p_revision integer,p_confirm boolean)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
DECLARE actor_id uuid:=tw_identity.actor();a tw_identity.storage_attempts_v2%rowtype;r tw_identity.attachment_reservations%rowtype;j uuid;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true)<>'authenticated' OR p_confirm IS DISTINCT FROM true OR p_revision IS NULL OR p_revision<1 THEN RAISE EXCEPTION 'Removal confirmation required' USING errcode='42501';END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.attachment_reservations x WHERE x.id=p_res AND x.submission_id=p_submission AND x.applicant_id=actor_id) THEN RAISE EXCEPTION 'Access denied' USING errcode='42501';END IF;
 a:=tw_identity.removal_target_v3(p_res,false);
 SELECT * INTO STRICT r FROM tw_identity.attachment_reservations WHERE id=p_res;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.data_submissions s WHERE s.id=p_submission AND s.revision=p_revision AND s.applicant_id=actor_id AND s.status='draft') THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001';END IF;
 INSERT INTO tw_identity.storage_removal_jobs_v3(attempt_id,reservation_id,org_id,requester_id,request_revision)
 VALUES(a.attempt_id,r.id,r.org_id,actor_id,p_revision) RETURNING job_id INTO j;
 UPDATE tw_identity.attachment_reservations SET cleanup_requested_at=clock_timestamp(),cleanup_key=j WHERE id=r.id;
 UPDATE tw_identity.data_submissions SET revision=revision+1,updated_at=now() WHERE id=p_submission;
 INSERT INTO tw_identity.audit(actor_id,org_id,event,target_id) VALUES(actor_id,r.org_id,'attachment_removal_requested',p_submission);
 RETURN j;
END $f$;
CREATE FUNCTION tw_identity.approve_committed_draft_removal_v3(p_job uuid,p_confirm boolean)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
DECLARE actor_id uuid:=tw_identity.actor();j tw_identity.storage_removal_jobs_v3%rowtype;a tw_identity.storage_attempts_v2%rowtype;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true)<>'authenticated' OR p_confirm IS DISTINCT FROM true THEN RAISE EXCEPTION 'Approval required' USING errcode='42501';END IF;
 SELECT * INTO STRICT j FROM tw_identity.storage_removal_jobs_v3 WHERE job_id=p_job;
 IF actor_id=j.requester_id OR NOT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=j.org_id AND o.owner_id=actor_id AND o.status='active' AND m.status='active') THEN RAISE EXCEPTION 'Independent owner approval required' USING errcode='42501';END IF;
 a:=tw_identity.removal_target_v3(j.reservation_id,true);
 IF a.attempt_id<>j.attempt_id OR NOT EXISTS(SELECT 1 FROM tw_identity.attachment_reservations r WHERE r.id=j.reservation_id AND r.cleanup_key=j.job_id) THEN RAISE EXCEPTION 'Removal scope mismatch' USING errcode='42501';END IF;
 UPDATE tw_identity.storage_removal_jobs_v3 SET state='approved',approved_by=actor_id,approved_at=clock_timestamp(),approval_expires_at=clock_timestamp()+interval '5 minutes'
 WHERE job_id=p_job AND state='requested';
 IF NOT FOUND THEN RAISE EXCEPTION 'Approval unavailable' USING errcode='40001';END IF;
 RETURN p_job;
END $f$;

-- Administrative spend is deliberately not a public RPC. A reference to
-- independently established exclusive-writer/quiescence evidence is mandatory;
-- it is not proof by itself. No machine login, no automatic retry.
CREATE FUNCTION tw_identity.spend_committed_draft_removal_v3(p_job uuid,p_writer_ref text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $f$
DECLARE j tw_identity.storage_removal_jobs_v3%rowtype;a tw_identity.storage_attempts_v2%rowtype;d uuid:=gen_random_uuid();
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' OR p_writer_ref IS NULL OR p_writer_ref!~'^[A-Za-z0-9._:-]{1,160}$' THEN RAISE EXCEPTION 'Removal administrator required' USING errcode='42501';END IF;
 SELECT * INTO STRICT j FROM tw_identity.storage_removal_jobs_v3 WHERE job_id=p_job;
 a:=tw_identity.removal_target_v3(j.reservation_id,true);
 SELECT * INTO STRICT j FROM tw_identity.storage_removal_jobs_v3 WHERE job_id=p_job FOR UPDATE;
 IF j.state<>'approved' OR j.approval_expires_at<=clock_timestamp() OR a.attempt_id<>j.attempt_id
 OR NOT EXISTS(SELECT 1 FROM tw_identity.attachment_reservations r WHERE r.id=j.reservation_id AND r.cleanup_key=j.job_id)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=j.org_id AND o.owner_id=j.approved_by AND o.status='active' AND m.status='active')
 THEN RAISE EXCEPTION 'Removal authorization unavailable' USING errcode='42501';END IF;
 UPDATE tw_identity.storage_removal_jobs_v3 SET state='spent',dispatch_id=d,spent_at=clock_timestamp(),writer_assurance_ref=p_writer_ref WHERE job_id=p_job;
 RETURN jsonb_build_object('jobId',j.job_id,'dispatchId',d,'attemptId',a.attempt_id,'destinationId',a.destination_id,'fingerprint',a.fingerprint,'mode',a.mode,'objectId',a.object_id,'generation',a.generation,'bytes',a.expected_bytes,'expiresAt',floor(extract(epoch from j.approval_expires_at)*1000)::bigint);
END $f$;
-- Observation only; even a positive result does NOT release capacity.
-- Keep existing retained-charge invariant unchanged until the complete
-- trusted absence-finalization path is installed. Unknown is terminal.
CREATE FUNCTION tw_identity.record_committed_draft_removal_v3(p_job uuid,p_dispatch uuid,p_digest text,p_observed boolean)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $f$
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' OR p_observed IS NULL OR (p_observed AND (p_digest IS NULL OR p_digest!~'^[a-f0-9]{64}$')) OR (NOT p_observed AND p_digest IS NOT NULL) THEN RAISE EXCEPTION 'Invalid administrative observation' USING errcode='42501';END IF;
 UPDATE tw_identity.storage_removal_jobs_v3 SET state=CASE WHEN p_observed THEN 'observed' ELSE 'unknown' END,observation_digest=p_digest,observed_at=CASE WHEN p_observed THEN clock_timestamp() ELSE NULL END
 WHERE job_id=p_job AND dispatch_id=p_dispatch AND state='spent';
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal observation unavailable' USING errcode='40001';END IF;
END $f$;
REVOKE ALL ON FUNCTION tw_identity.guard_storage_removal_job_v3(),tw_identity.removal_target_v3(uuid,boolean),tw_identity.request_committed_draft_removal_v3(uuid,uuid,integer,boolean),tw_identity.approve_committed_draft_removal_v3(uuid,boolean),tw_identity.spend_committed_draft_removal_v3(uuid,text),tw_identity.record_committed_draft_removal_v3(uuid,uuid,text,boolean) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
