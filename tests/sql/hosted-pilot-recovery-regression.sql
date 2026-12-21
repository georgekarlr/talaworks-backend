-- Disposable continuation only; machine admission and binding inputs are synthetic.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' OR EXISTS(SELECT 1 FROM pg_roles WHERE rolname='tw_attachment_http_cleanup_owner')
 OR (SELECT count(*) FROM tw_identity.storage_recovery_jobs_v2 WHERE opened_at IS NULL)<>1
 THEN RAISE EXCEPTION 'Expected private recovery checkpoint'; END IF;
END $guard$;
CREATE ROLE tw_attachment_http_cleanup_owner NOLOGIN NOINHERIT NOBYPASSRLS;
CREATE FUNCTION tw_attachment_http_private.machine_ok(p_purpose text)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $machine$
 SELECT p_purpose='cleanup' AND current_setting('pilot.inspection.machine',true)='approved'
$machine$;
\i :recovery_functions
ALTER FUNCTION tw_attachment_http_private.inspection_job_v2(uuid,uuid,uuid,uuid,jsonb,boolean) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb) OWNER TO tw_attachment_http_cleanup_owner;
ALTER FUNCTION tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text) OWNER TO tw_attachment_http_cleanup_owner;
REVOKE ALL ON FUNCTION tw_attachment_http_private.machine_ok(text),tw_identity.storage_inspection_immutable_v2(),tw_attachment_http_private.inspection_job_v2(uuid,uuid,uuid,uuid,jsonb,boolean),tw_attachment_http_private.recovery_open_v2(uuid,uuid,uuid,uuid,jsonb),tw_attachment_http_private.recovery_observe_v2(uuid,uuid,uuid,uuid,jsonb,uuid,text,text,text) FROM PUBLIC,anon,authenticated;
CREATE TRIGGER storage_inspection_immutable_v2 BEFORE UPDATE ON tw_identity.storage_recovery_jobs_v2 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_inspection_immutable_v2();
GRANT USAGE ON SCHEMA tw_identity,tw_attachment_http_private,pilot_publication_fixture TO tw_attachment_http_cleanup_owner;
GRANT SELECT ON tw_identity.storage_recovery_jobs_v2,tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2,tw_identity.storage_attempt_budget_v2,pilot_publication_fixture.binding TO tw_attachment_http_cleanup_owner;
GRANT SELECT(id,state) ON tw_identity.principals TO tw_attachment_http_cleanup_owner;
GRANT SELECT(subject) ON tw_attachment_http_private.registry TO tw_attachment_http_cleanup_owner;
GRANT UPDATE(assertion_id,opened_at,evidence,completed_at) ON tw_identity.storage_recovery_jobs_v2 TO tw_attachment_http_cleanup_owner;
GRANT UPDATE(recovery_frozen_at) ON tw_identity.storage_attempts_v2 TO tw_attachment_http_cleanup_owner;
GRANT UPDATE(singleton) ON tw_identity.storage_attempt_budget_v2 TO tw_attachment_http_cleanup_owner;
GRANT EXECUTE ON FUNCTION tw_identity.actor(),tw_identity.physical_binding_matches(uuid,text,text),tw_identity.storage_lock_budget_v2(),tw_attachment_http_private.machine_ok(text) TO tw_attachment_http_cleanup_owner;
ALTER TABLE tw_attachment_http_private.registry ENABLE ROW LEVEL SECURITY;
CREATE POLICY storage_inspection_job_read_v2 ON tw_identity.storage_recovery_jobs_v2 FOR SELECT TO tw_attachment_http_cleanup_owner USING(true);
CREATE POLICY storage_inspection_job_update_v2 ON tw_identity.storage_recovery_jobs_v2 FOR UPDATE TO tw_attachment_http_cleanup_owner USING(completed_at IS NULL) WITH CHECK(true);
CREATE POLICY storage_inspection_attempt_read_v2 ON tw_identity.storage_attempts_v2 FOR SELECT TO tw_attachment_http_cleanup_owner USING(published_at IS NULL AND cleaned_at IS NULL AND phase IN ('executing','uncertain'));
CREATE POLICY storage_inspection_attempt_freeze_v2 ON tw_identity.storage_attempts_v2 FOR UPDATE TO tw_attachment_http_cleanup_owner USING(published_at IS NULL AND cleaned_at IS NULL AND phase IN ('executing','uncertain') AND recovery_frozen_at IS NULL) WITH CHECK(published_at IS NULL AND cleaned_at IS NULL AND phase IN ('executing','uncertain') AND recovery_frozen_at IS NOT NULL);
CREATE POLICY storage_inspection_dispatch_read_v2 ON tw_identity.storage_dispatch_v2 FOR SELECT TO tw_attachment_http_cleanup_owner USING(state IN ('spent','unknown'));
CREATE POLICY storage_inspection_budget_read_v2 ON tw_identity.storage_attempt_budget_v2 FOR SELECT TO tw_attachment_http_cleanup_owner USING(true);
CREATE POLICY storage_inspection_budget_lock_v2 ON tw_identity.storage_attempt_budget_v2 FOR UPDATE TO tw_attachment_http_cleanup_owner USING(true) WITH CHECK(false);
CREATE POLICY storage_inspection_principal_read_v2 ON tw_identity.principals FOR SELECT TO tw_attachment_http_cleanup_owner USING(EXISTS(SELECT 1 FROM tw_identity.storage_recovery_jobs_v2 j WHERE j.operator_id=principals.id OR j.approved_by=principals.id));
CREATE POLICY storage_inspection_registry_read_v2 ON tw_attachment_http_private.registry FOR SELECT TO tw_attachment_http_cleanup_owner USING(true);
DO $review$
DECLARE j tw_identity.storage_recovery_jobs_v2%rowtype; a tw_identity.storage_attempts_v2%rowtype; d tw_identity.storage_dispatch_v2%rowtype;
 org uuid; assertion uuid:=gen_random_uuid(); manifest jsonb; opened jsonb; before_hold bigint; before_attempt bigint; before_job bigint; after_hold bigint;
 before_used bigint; before_reserved bigint; expected_evidence jsonb; before_dispatch jsonb; before_reservation jsonb; digest text:=repeat('e',64);
BEGIN
 SELECT * INTO STRICT j FROM tw_identity.storage_recovery_jobs_v2;
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=j.attempt_id;
 SELECT * INTO STRICT d FROM tw_identity.storage_dispatch_v2 WHERE operation_id=j.operation_id;
 SELECT org_id INTO STRICT org FROM tw_identity.data_submissions WHERE id=a.submission_id;
 SELECT remaining_bytes INTO STRICT before_hold FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id;
 before_attempt:=octet_length(convert_to(to_jsonb(a)::text,'UTF8'));
 before_job:=octet_length(convert_to(to_jsonb(j)::text,'UTF8'));
 before_dispatch:=to_jsonb(d);
 SELECT to_jsonb(r) INTO STRICT before_reservation FROM tw_identity.attachment_reservations r WHERE id=a.applicant_reservation_id;
 manifest:=jsonb_build_array(jsonb_build_object('destinationId',a.destination_id,'mode',a.mode,'fingerprint',a.fingerprint));
 PERFORM set_config('pilot.inspection.machine','denied',true);
 BEGIN
  PERFORM tw_attachment_http_private.recovery_open_v2(j.job_id,j.operator_id,j.operator_session,assertion,manifest);
  RAISE EXCEPTION 'machine denial bypassed';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Inspection denied' THEN RAISE; END IF;
 END;
 PERFORM set_config('pilot.inspection.machine','approved',true);
 EXECUTE 'SET LOCAL ROLE authenticated';
 BEGIN
  PERFORM tw_attachment_http_private.recovery_open_v2(j.job_id,j.operator_id,j.operator_session,assertion,manifest);
  RAISE EXCEPTION 'client executed private recovery';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 EXECUTE 'RESET ROLE';
 BEGIN
  PERFORM tw_attachment_http_private.recovery_open_v2(j.job_id,j.operator_id,j.operator_session,assertion,'[]'::jsonb);
  RAISE EXCEPTION 'wrong binding accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Inspection scope denied' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_attachment_http_private.recovery_open_v2(j.job_id,j.operator_id,gen_random_uuid(),assertion,manifest);
  RAISE EXCEPTION 'wrong session accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Inspection scope denied' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_attachment_http_private.recovery_observe_v2(j.job_id,j.operator_id,j.operator_session,assertion,manifest,d.operation_id,d.intent_digest,a.provider_session,digest);
  RAISE EXCEPTION 'observation before freeze accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Inspection scope denied' THEN RAISE; END IF;
 END;
 opened:=tw_attachment_http_private.recovery_open_v2(j.job_id,j.operator_id,j.operator_session,assertion,manifest);
 IF opened->>'attemptId' IS DISTINCT FROM a.attempt_id::text OR opened->'operation'->>'operationId' IS DISTINCT FROM d.operation_id::text OR opened->>'action' IS DISTINCT FROM 'inspect' THEN RAISE EXCEPTION 'inspection projection mismatch'; END IF;
 BEGIN
  PERFORM tw_attachment_http_private.recovery_open_v2(j.job_id,j.operator_id,j.operator_session,assertion,manifest);
  RAISE EXCEPTION 'second open accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 BEGIN
  PERFORM tw_attachment_http_private.recovery_observe_v2(j.job_id,j.operator_id,j.operator_session,gen_random_uuid(),manifest,d.operation_id,d.intent_digest,a.provider_session,digest);
  RAISE EXCEPTION 'wrong assertion accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Inspection scope denied' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_attachment_http_private.recovery_observe_v2(j.job_id,j.operator_id,j.operator_session,assertion,manifest,d.operation_id,repeat('f',64),a.provider_session,digest);
  RAISE EXCEPTION 'wrong intent accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Inspection evidence conflict' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_attachment_http_private.recovery_observe_v2(j.job_id,j.operator_id,j.operator_session,assertion,manifest,d.operation_id,d.intent_digest,repeat('q',513),digest);
  RAISE EXCEPTION 'overlong provider identifier accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Inspection evidence conflict' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_attachment_http_private.recovery_observe_v2(j.job_id,j.operator_id,j.operator_session,assertion,manifest,d.operation_id,d.intent_digest,'wrong-provider',digest);
  RAISE EXCEPTION 'wrong provider session accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Inspection evidence conflict' THEN RAISE; END IF;
 END;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_recovery_jobs_v2 WHERE job_id=j.job_id AND (completed_at IS NOT NULL OR evidence IS NOT NULL)) THEN RAISE EXCEPTION 'denied evidence changed job'; END IF;
 IF tw_attachment_http_private.recovery_observe_v2(j.job_id,j.operator_id,j.operator_session,assertion,manifest,d.operation_id,d.intent_digest,a.provider_session,digest) IS DISTINCT FROM true THEN RAISE EXCEPTION 'matching recovery observation denied'; END IF;
 expected_evidence:=jsonb_build_object('kind','positive-observation','providerId',a.provider_session,'operationId',d.operation_id,'intentDigest',d.intent_digest,'evidenceDigest',digest);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_recovery_jobs_v2 x WHERE x.job_id=j.job_id AND x.evidence=expected_evidence AND x.completed_at IS NOT NULL AND x.assertion_id=assertion)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 x WHERE x.attempt_id=a.attempt_id AND x.phase='uncertain' AND x.recovery_frozen_at IS NOT NULL AND x.cleaned_at IS NULL AND x.published_at IS NULL AND x.generation IS NULL)
 OR (SELECT to_jsonb(t) FROM tw_identity.storage_dispatch_v2 t WHERE operation_id=d.operation_id) IS DISTINCT FROM before_dispatch
 OR (SELECT to_jsonb(r) FROM tw_identity.attachment_reservations r WHERE id=a.applicant_reservation_id) IS DISTINCT FROM before_reservation
 THEN RAISE EXCEPTION 'observation resumed, published or released unresolved work'; END IF;
 SELECT remaining_bytes INTO STRICT after_hold FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id;
 IF after_hold<=0 OR after_hold IS DISTINCT FROM before_hold
  - greatest(0,(SELECT octet_length(convert_to(to_jsonb(t)::text,'UTF8')) FROM tw_identity.storage_attempts_v2 t WHERE attempt_id=a.attempt_id)-before_attempt)
  - greatest(0,(SELECT octet_length(convert_to(to_jsonb(t)::text,'UTF8')) FROM tw_identity.storage_recovery_jobs_v2 t WHERE job_id=j.job_id)-before_job)
 THEN RAISE EXCEPTION 'inspection reserve not retained or incorrectly charged'; END IF;
 SELECT used_bytes,reserved_bytes INTO STRICT before_used,before_reserved FROM tw_identity.organization_database_quota_v1 WHERE org_id=org;
 -- Completed jobs remain readable but cannot be locked for update by
 -- the restricted owner: the actual UPDATE policy excludes them.
 EXECUTE 'SET LOCAL ROLE tw_attachment_http_cleanup_owner';
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_recovery_jobs_v2 x WHERE x.job_id=j.job_id AND x.completed_at IS NOT NULL)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_recovery_jobs_v2 x WHERE x.job_id=j.job_id FOR UPDATE)
 THEN RAISE EXCEPTION 'completed inspection RLS visibility/lock mismatch'; END IF;
 EXECUTE 'RESET ROLE';
 BEGIN
  PERFORM tw_attachment_http_private.recovery_observe_v2(j.job_id,j.operator_id,j.operator_session,assertion,manifest,d.operation_id,d.intent_digest,a.provider_session,digest);
  RAISE EXCEPTION 'completed inspection reopened';
 EXCEPTION WHEN no_data_found THEN
  -- SELECT INTO STRICT ... FOR UPDATE cannot see the completed row.
  -- The earlier direct role assertion verifies the actual RLS boundary.
  NULL;
 END;
 BEGIN
  UPDATE tw_identity.storage_recovery_jobs_v2 SET evidence='{}'::jsonb WHERE job_id=j.job_id;
  RAISE EXCEPTION 'completed evidence mutable';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Inspection history immutable' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.storage_spend_v2(a.attempt_id,gen_random_uuid(),2,'finish',repeat('d',64),NULL,NULL,NULL,NULL);
  RAISE EXCEPTION 'frozen attempt resumed';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Attempt unavailable' THEN RAISE; END IF;
 END;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND used_bytes=before_used AND reserved_bytes=before_reserved)
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id) IS DISTINCT FROM after_hold THEN RAISE EXCEPTION 'denied replay changed accounting'; END IF;
 PERFORM pg_temp.assert_storage_meter(org);
 RAISE NOTICE 'PASS actual recovery inspection and observation: scope, frozen unknown dispatch, immutable evidence, retained hold and independent accounting';
END $review$;
