-- Disposable-only continuation of the verified staff multipart case.
-- Actual single-file record/publication, approval-release and visibility
-- functions. No physical object, download, signed machine or hosted mutation.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
 IF session_user<>'fixture' OR current_user<>'fixture' OR current_database()<>'postgres'
 OR current_setting('listen_addresses')<>'' OR EXISTS(SELECT 1 FROM tw_identity.approval_output_releases)
 OR (SELECT count(*) FROM tw_identity.storage_attempts_v2 WHERE output_draft_id IS NOT NULL AND published_at IS NOT NULL)<>1
 THEN RAISE EXCEPTION 'Expected private staged output checkpoint'; END IF;
END $guard$;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS approval_output_downloads_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN IF NOT EXISTS attachment_downloads_enabled boolean NOT NULL DEFAULT false;
UPDATE tw_identity.data_intake_gate SET approval_output_downloads_enabled=true,attachment_downloads_enabled=true WHERE singleton;
-- Fixture-only registration projection; not proof of physical readability.
CREATE FUNCTION tw_identity.runtime_destination_registered(p_destination uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $registered$
 SELECT EXISTS(SELECT 1 FROM pilot_publication_fixture.binding b WHERE b.destination_id=p_destination AND b.configured)
$registered$;
\i :output_release_functions
REVOKE ALL ON FUNCTION tw_identity.runtime_destination_registered(uuid),tw_identity.storage_single_record_v2(uuid,uuid,text,text,text),tw_identity.storage_publish_single_v2(uuid,uuid,uuid,text,bigint,text,text),tw_identity.lock_output_draft(uuid),tw_identity.guard_released_output(),tw_identity.guard_output_release_immutable(),tw_identity.mark_output_for_cleanup(uuid,uuid),tw_identity.output_ready_for_release(uuid,jsonb,uuid),tw_identity.guard_output_release_insert(),tw_identity.approve_and_release_output(uuid,integer,integer,text,boolean),tw_identity.guard_approval_output_decision(),tw_identity.released_output_scope(uuid),tw_identity.released_output_rows(uuid),tw_identity.released_output_list(uuid) FROM PUBLIC,anon,authenticated;
CREATE TRIGGER freeze_released_draft BEFORE UPDATE OR DELETE ON tw_identity.approval_output_drafts FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_released_output();
CREATE TRIGGER freeze_released_reservation BEFORE INSERT OR UPDATE OR DELETE ON tw_identity.approval_output_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_released_output();
CREATE TRIGGER output_release_immutable BEFORE UPDATE OR DELETE ON tw_identity.approval_output_releases FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_output_release_immutable();
CREATE TRIGGER validate_output_release_insert BEFORE INSERT ON tw_identity.approval_output_releases FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_output_release_insert();
CREATE TRIGGER approval_output_release_boundary BEFORE INSERT OR UPDATE ON tw_identity.data_case_workflow FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_approval_output_decision();
DO $seed$
DECLARE a tw_identity.storage_attempts_v2%rowtype; inv uuid; org uuid;
 aid uuid:=gen_random_uuid(); res uuid:=gen_random_uuid(); obj uuid:=gen_random_uuid(); op uuid:=gen_random_uuid();
 expiry timestamptz:=clock_timestamp()+interval '1 hour';
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE output_draft_id IS NOT NULL AND published_at IS NOT NULL;
 SELECT org_id INTO STRICT org FROM tw_identity.data_submissions WHERE id=a.submission_id;
 SELECT invoice_id INTO STRICT inv FROM tw_billing_private.organization_entitlement WHERE org_id=org;
 UPDATE tw_billing_private.organization_invoices SET period_end=clock_timestamp()+interval '1 hour' WHERE invoice_id=inv;
 -- Separate single transfer on the same staged draft, at its next revision.
 -- Admission/claim is still synthetic; actual spend and record below.
 INSERT INTO tw_identity.approval_output_reservations(id,draft_id,destination_id,slot_id,request_key,object_id,expected_bytes,expected_mime,expected_sha256,expires_at,attempt_id,claim_revision)
 VALUES(res,a.output_draft_id,a.destination_id,a.slot_id,gen_random_uuid(),obj,512,'application/pdf',repeat('c',64),expiry,aid,a.draft_revision+1);
 INSERT INTO tw_identity.storage_attempts_v2(attempt_id,output_reservation_id,output_draft_id,submission_id,actor_id,session_id,destination_id,fingerprint,mode,object_id,slot_id,draft_revision,case_revision,expected_bytes,expected_sha256,expected_mime,transfer_kind,expires_at)
 VALUES(aid,res,a.output_draft_id,a.submission_id,a.actor_id,a.session_id,a.destination_id,a.fingerprint,a.mode,obj,a.slot_id,a.draft_revision+1,a.case_revision,512,repeat('c',64),'application/pdf','single',expiry);
 IF tw_identity.storage_spend_v2(aid,op,1,'put',repeat('d',64),NULL,NULL,NULL,NULL) IS DISTINCT FROM true THEN RAISE EXCEPTION 'single spend denied'; END IF;
 BEGIN
  PERFORM tw_identity.storage_single_record_v2(aid,op,repeat('f',64),repeat('e',64),repeat('t',512));
  RAISE EXCEPTION 'wrong intent accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Observation unavailable' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.storage_single_record_v2(aid,op,repeat('d',64),repeat('e',64),repeat('t',513));
  RAISE EXCEPTION 'overlong generation accepted';
 EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM<>'Invalid generation' THEN RAISE; END IF;
 END;
 IF EXISTS(SELECT 1 FROM tw_identity.approval_output_reservations WHERE id=res AND generation IS NOT NULL) THEN RAISE EXCEPTION 'denied record changed reservation'; END IF;
 IF tw_identity.storage_single_record_v2(aid,op,repeat('d',64),repeat('e',64),repeat('t',512)) IS DISTINCT FROM true THEN RAISE EXCEPTION 'single stored record denied'; END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 WHERE attempt_id=aid AND phase='stored' AND generation=repeat('t',512))
 OR NOT EXISTS(SELECT 1 FROM tw_identity.approval_output_reservations WHERE id=res AND generation=repeat('t',512) AND committed_at IS NULL)
 THEN RAISE EXCEPTION 'single record not atomic'; END IF;
 PERFORM pg_temp.assert_storage_meter(org);
 PERFORM set_config('pilot.single_output_attempt',aid::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a.actor_id,'session_id',a.session_id)::text,true);
 PERFORM set_config('tw.runtime_destinations',jsonb_build_array(jsonb_build_object('destinationId',a.destination_id,'mode',a.mode,'fingerprint',a.fingerprint))::text,true);
END $seed$;
-- Same disposable privileged bridge boundary as 49D.13.
CREATE FUNCTION pilot_publication_fixture.exercise_single_output() RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $exercise$
DECLARE a tw_identity.storage_attempts_v2%rowtype; s tw_identity.data_submissions%rowtype; inv uuid; result jsonb; replay jsonb; attachment uuid;
 old_used bigint; old_reserved bigint; other_hold bigint; other_attempt uuid; charged numeric;
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=current_setting('pilot.single_output_attempt')::uuid;
 SELECT * INTO STRICT s FROM tw_identity.data_submissions WHERE id=a.submission_id;
 SELECT invoice_id INTO STRICT inv FROM tw_billing_private.organization_entitlement WHERE org_id=s.org_id;
 SELECT attempt_id INTO STRICT other_attempt FROM tw_identity.storage_recovery_jobs_v2;
 SELECT remaining_bytes INTO STRICT other_hold FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=other_attempt;
 charged:=tw_identity.destination_charged_bytes(a.destination_id);
 SELECT used_bytes,reserved_bytes INTO STRICT old_used,old_reserved FROM tw_identity.organization_database_quota_v1 WHERE org_id=s.org_id;
 BEGIN
  PERFORM tw_identity.storage_receipt_v2(a.actor_id,a.session_id,s.id,a.output_draft_id,a.output_reservation_id,a.case_revision,a.draft_revision,'single',NULL,a.expected_bytes,a.expected_sha256);
  RAISE EXCEPTION 'unpublished single receipt returned';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Single transfer unresolved' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.storage_publish_single_v2(a.actor_id,a.session_id,a.attempt_id,'wrong-generation',a.expected_bytes,a.expected_sha256,a.expected_mime);
  RAISE EXCEPTION 'wrong generation published';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Publication unavailable' THEN RAISE; END IF;
 END;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=s.org_id AND used_bytes=old_used AND reserved_bytes=old_reserved) THEN RAISE EXCEPTION 'single denial changed meter'; END IF;
 UPDATE tw_billing_private.organization_invoices SET period_end=clock_timestamp()-interval '1 minute' WHERE invoice_id=inv;
 result:=tw_identity.storage_publish_single_v2(a.actor_id,a.session_id,a.attempt_id,a.generation,a.expected_bytes,a.expected_sha256,a.expected_mime);
 attachment:=(result->>'attachmentId')::uuid;
 IF result IS DISTINCT FROM jsonb_build_object('attachmentId',attachment,'submissionId',s.id,'draftId',a.output_draft_id,'slotId',a.slot_id,'revision',a.draft_revision+1,'bytes',a.expected_bytes,'mime',a.expected_mime)
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=a.attempt_id) IS DISTINCT FROM 0::bigint
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=other_attempt) IS DISTINCT FROM other_hold
 OR tw_identity.destination_charged_bytes(a.destination_id) IS DISTINCT FROM charged
 OR EXISTS(SELECT 1 FROM tw_identity.approval_output_releases WHERE submission_id=s.id)
 THEN RAISE EXCEPTION 'single publication changed release or reserves'; END IF;
 SELECT used_bytes,reserved_bytes INTO STRICT old_used,old_reserved FROM tw_identity.organization_database_quota_v1 WHERE org_id=s.org_id;
 replay:=tw_identity.storage_receipt_v2(a.actor_id,a.session_id,s.id,a.output_draft_id,a.output_reservation_id,a.case_revision,a.draft_revision,'single',NULL,a.expected_bytes,a.expected_sha256);
 IF replay IS DISTINCT FROM result THEN RAISE EXCEPTION 'single receipt mismatch'; END IF;
 BEGIN
  PERFORM tw_identity.storage_receipt_v2(a.actor_id,a.session_id,s.id,a.output_draft_id,a.output_reservation_id,a.case_revision,a.draft_revision,'single',NULL,a.expected_bytes,repeat('f',64));
  RAISE EXCEPTION 'wrong hash receipt returned';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Receipt scope denied' THEN RAISE; END IF;
 END;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=s.org_id AND used_bytes=old_used AND reserved_bytes=old_reserved) THEN RAISE EXCEPTION 'single replay changed meter'; END IF;
 PERFORM pg_temp.assert_storage_meter(s.org_id);
 RAISE NOTICE 'PASS canonical staff single record, publication, redacted receipt and independent reserves';
END $exercise$;
REVOKE ALL ON FUNCTION pilot_publication_fixture.exercise_single_output() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION pilot_publication_fixture.exercise_single_output() TO tw_attachment_http_transfer;
SET LOCAL SESSION AUTHORIZATION authenticator;
SET LOCAL ROLE tw_attachment_http_transfer;
SELECT pilot_publication_fixture.exercise_single_output();
RESET ROLE;
RESET SESSION AUTHORIZATION;
REVOKE EXECUTE ON FUNCTION pilot_publication_fixture.exercise_single_output() FROM tw_attachment_http_transfer;
DO $release$
DECLARE a tw_identity.storage_attempts_v2%rowtype; s tw_identity.data_submissions%rowtype; d tw_identity.approval_output_drafts%rowtype; inv uuid;
 applicant_claim text; owner_claim text; result jsonb; expected jsonb; charged numeric; other_hold bigint; other_attempt uuid; before_used bigint; before_reserved bigint;
BEGIN
 SELECT * INTO STRICT a FROM tw_identity.storage_attempts_v2 WHERE attempt_id=current_setting('pilot.single_output_attempt')::uuid;
 SELECT * INTO STRICT s FROM tw_identity.data_submissions WHERE id=a.submission_id;
 SELECT * INTO STRICT d FROM tw_identity.approval_output_drafts WHERE id=a.output_draft_id;
 SELECT invoice_id INTO STRICT inv FROM tw_billing_private.organization_entitlement WHERE org_id=s.org_id;
 SELECT attempt_id INTO STRICT other_attempt FROM tw_identity.storage_recovery_jobs_v2;
 SELECT remaining_bytes INTO STRICT other_hold FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=other_attempt;
 charged:=tw_identity.destination_charged_bytes(a.destination_id);
 applicant_claim:=jsonb_build_object('sub',s.applicant_id,'session_id','49900000-0000-4000-8000-000000000004')::text;
 owner_claim:=jsonb_build_object('sub',a.actor_id,'session_id',a.session_id)::text;
 -- Applicant projection uses actual authorization, not raw private reads.
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 IF tw_identity.released_output_list(s.id) IS DISTINCT FROM jsonb_build_object('submissionId',s.id,'items','[]'::jsonb) THEN RAISE EXCEPTION 'staged output visible to applicant'; END IF;
 BEGIN
  PERFORM tw_identity.approve_and_release_output(d.id,s.revision,d.revision,'Reviewed',true);
  RAISE EXCEPTION 'applicant released output';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 UPDATE tw_billing_private.organization_invoices SET period_end=clock_timestamp()+interval '1 hour' WHERE invoice_id=inv;
 SELECT used_bytes,reserved_bytes INTO STRICT before_used,before_reserved FROM tw_identity.organization_database_quota_v1 WHERE org_id=s.org_id;
 BEGIN
  PERFORM public.tw_d1_staff_command(s.org_id,s.group_id,s.id,s.revision,'approve','Reviewed');
  RAISE EXCEPTION 'plain approval bypassed output release';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Verified output release required' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.approve_and_release_output(d.id,s.revision,d.revision,'Reviewed',false);
  RAISE EXCEPTION 'release without confirmation accepted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Approval denied' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.approve_and_release_output(d.id,s.revision,d.revision-1,'Reviewed',true);
  RAISE EXCEPTION 'stale release accepted';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Output revision conflict' THEN RAISE; END IF;
 END;
 BEGIN
  UPDATE tw_identity.approval_output_reservations SET cleanup_key=gen_random_uuid(),cleanup_requested_at=clock_timestamp() WHERE id=a.output_reservation_id;
  PERFORM tw_identity.approve_and_release_output(d.id,s.revision,d.revision,'Reviewed',true);
  RAISE EXCEPTION 'pending cleanup released';
 EXCEPTION WHEN serialization_failure THEN IF SQLERRM<>'Output not ready' THEN RAISE; END IF;
 END;
 BEGIN
  PERFORM tw_identity.approve_and_release_output(d.id,s.revision,d.revision,'',true);
  RAISE EXCEPTION 'invalid approval reason accepted';
 EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM<>'Reason required' THEN RAISE; END IF;
 END;
 IF EXISTS(SELECT 1 FROM tw_identity.approval_output_releases WHERE submission_id=s.id)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_case_workflow WHERE submission_id=s.id AND state='in_review' AND decision IS NULL)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=s.org_id AND used_bytes=before_used AND reserved_bytes=before_reserved)
 THEN RAISE EXCEPTION 'denied release changed case or meter'; END IF;
 result:=tw_identity.approve_and_release_output(d.id,s.revision,d.revision,'Reviewed',true);
 IF result->'workflow'->>'decision' IS DISTINCT FROM 'approved'
 OR NOT EXISTS(SELECT 1 FROM tw_identity.approval_output_releases WHERE submission_id=s.id AND draft_id=d.id AND case_revision=s.revision AND draft_revision=d.revision AND released_by=a.actor_id)
 OR (SELECT revision FROM tw_identity.data_submissions WHERE id=s.id) IS DISTINCT FROM s.revision+1 THEN RAISE EXCEPTION 'approval and release not atomic'; END IF;
 PERFORM set_config('request.jwt.claims',applicant_claim,true);
 result:=tw_identity.released_output_list(s.id);
 SELECT jsonb_build_object('submissionId',s.id,'items',jsonb_agg(jsonb_build_object('attachmentId',r.attachment_id,'slotId',r.slot_id,'label','Output','bytes',r.expected_bytes,'mime',r.expected_mime,'available',true) ORDER BY r.slot_id,r.attachment_id)) INTO expected FROM tw_identity.approval_output_reservations r WHERE r.draft_id=d.id;
 IF result IS DISTINCT FROM expected OR jsonb_array_length(result->'items')<>2 THEN RAISE EXCEPTION 'released projection not exact or redacted'; END IF;
 PERFORM set_config('request.jwt.claims','{"sub":"49800000-0000-4000-8000-000000000003","session_id":"49900000-0000-4000-8000-000000000003"}',true);
 BEGIN
  PERFORM tw_identity.released_output_list(s.id);
  RAISE EXCEPTION 'foreign account read released output';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Access denied' THEN RAISE; END IF;
 END;
 PERFORM set_config('request.jwt.claims',owner_claim,true);
 BEGIN
  UPDATE tw_identity.approval_output_drafts SET revision=revision+1 WHERE id=d.id;
  RAISE EXCEPTION 'released draft mutable';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Released outputs are immutable' THEN RAISE; END IF;
 END;
 BEGIN
  UPDATE tw_identity.approval_output_reservations SET cleanup_key=gen_random_uuid() WHERE id=a.output_reservation_id;
  RAISE EXCEPTION 'released reservation mutable';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Released outputs are immutable' THEN RAISE; END IF;
 END;
 BEGIN
  DELETE FROM tw_identity.approval_output_releases WHERE draft_id=d.id;
  RAISE EXCEPTION 'release history deleted';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM<>'Output release is immutable' THEN RAISE; END IF;
 END;
 IF tw_identity.destination_charged_bytes(a.destination_id) IS DISTINCT FROM charged
 OR (SELECT remaining_bytes FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=other_attempt) IS DISTINCT FROM other_hold
 THEN RAISE EXCEPTION 'release changed storage or recovery hold'; END IF;
 PERFORM pg_temp.assert_storage_meter(s.org_id);
 RAISE NOTICE 'PASS atomic approval and release, pre-release invisibility, exact applicant projection, outsider denial, immutability and quota';
END $release$;
