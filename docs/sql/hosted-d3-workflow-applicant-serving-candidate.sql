-- Inactive applicant-only lifecycle HTTP bridge. No provider activity,
-- public grants, staff role selection, or activation.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_admissions,tw_identity.workflow_visits,tw_identity.workflow_submission_units IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_group_activation_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 THEN RAISE EXCEPTION 'Inactive applicant serving prerequisites required';END IF;
END $guard$;
ALTER TABLE tw_identity.data_intake_gate
 ADD COLUMN workflow_applicant_serving_enabled boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT workflow_applicant_serving_review_only_v1 CHECK(NOT workflow_applicant_serving_enabled);
CREATE FUNCTION tw_identity.workflow_applicant_command_v1(op text,q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE expected text[];base text[]:=ARRAY['organizationId','groupId','applicationId','visitId'];
 k text;org uuid;gid uuid;app uuid;vid uuid;sid uuid;uid uuid;v tw_identity.workflow_visits%rowtype;
 w tw_identity.workflow_versions%rowtype;ver integer;lim integer;result jsonb;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR tw_identity.actor() IS DISTINCT FROM auth.uid()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_applicant_serving_enabled)
 THEN RAISE EXCEPTION 'Applicant serving unavailable' USING errcode='42501';END IF;
 expected:=CASE op
 WHEN 'applicantAdmission' THEN ARRAY['organizationId','groupId']
 WHEN 'applicantStart' THEN ARRAY['organizationId','groupId','version','requestKey','confirm']
 WHEN 'applicantGuide' THEN ARRAY['organizationId','groupId','version']
 WHEN 'applicantJourneys' THEN ARRAY['organizationId','after','limit']
 WHEN 'applicantVisits' THEN ARRAY['organizationId','applicationId','after','limit']
 WHEN 'applicantSteps' THEN base||ARRAY['after','limit']
 WHEN 'applicantUnits' THEN base||ARRAY['stepInstanceId','after','limit']
 WHEN 'applicantUnitDetail' THEN base||ARRAY['stepInstanceId','submissionId','history']
 WHEN 'applicantSave' THEN base||ARRAY['stepInstanceId','submissionId','visitRevision','stepRevision','submissionRevision','answers']
 WHEN 'applicantSubmit' THEN base||ARRAY['stepInstanceId','submissionId','visitRevision','stepRevision','submissionRevision','answers','confirm']
 ELSE NULL END;
 IF expected IS NULL OR NOT coalesce(tw_identity.workflow_exact_keys(q,expected),false)
 THEN RAISE EXCEPTION 'Invalid applicant command' USING errcode='22023';END IF;
 FOREACH k IN ARRAY ARRAY['organizationId','groupId','applicationId','visitId','stepInstanceId','submissionId','requestKey'] LOOP
  IF k=ANY(expected) AND NOT coalesce(tw_identity.workflow_uuid(q->k),false) THEN RAISE EXCEPTION 'Invalid scope';END IF;
 END LOOP;
 FOREACH k IN ARRAY ARRAY['version','visitRevision','stepRevision','submissionRevision'] LOOP
  IF k=ANY(expected) AND NOT coalesce(tw_identity.workflow_integer(q->k,1,2147483647),false) THEN RAISE EXCEPTION 'Invalid revision';END IF;
 END LOOP;
 IF 'confirm'=ANY(expected) AND q->'confirm' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'Confirmation required';END IF;
 IF 'history'=ANY(expected) AND jsonb_typeof(q->'history') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'Invalid history scope';END IF;
 IF 'limit'=ANY(expected) THEN
  IF NOT coalesce(tw_identity.workflow_integer(q->'limit',1,10),false) THEN RAISE EXCEPTION 'Invalid page';END IF;
  lim:=(q->>'limit')::integer;
  IF q->'after' IS DISTINCT FROM 'null'::jsonb AND NOT (CASE WHEN op IN ('applicantVisits','applicantSteps')
   THEN coalesce(tw_identity.workflow_integer(q->'after',1,2147483647),false) ELSE coalesce(tw_identity.workflow_uuid(q->'after'),false) END)
  THEN RAISE EXCEPTION 'Invalid cursor';END IF;
 END IF;
 org:=(q->>'organizationId')::uuid;gid:=(q->>'groupId')::uuid;app:=(q->>'applicationId')::uuid;vid:=(q->>'visitId')::uuid;
 sid:=(q->>'stepInstanceId')::uuid;uid:=(q->>'submissionId')::uuid;ver:=(q->>'version')::integer;
 -- Serialize with attachment reserve/publish/detach and completion.
 PERFORM tw_identity.storage_lock_budget_v2();
 IF op IN ('applicantAdmission','applicantStart','applicantGuide') THEN
  PERFORM tw_identity.workflow_require_lifecycle();
  PERFORM 1 FROM tw_identity.organizations WHERE id=org AND status='active' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Admission unavailable';END IF;
  PERFORM 1 FROM tw_identity.groups WHERE org_id=org AND id=gid AND status='active' FOR UPDATE;
  IF NOT FOUND OR NOT coalesce(tw_identity.native_applicant_eligible(org,gid),false)
  OR EXISTS(SELECT 1 FROM tw_identity.intake_rule_versions WHERE org_id=org AND group_id=gid)
  OR EXISTS(SELECT 1 FROM tw_identity.data_submissions WHERE org_id=org AND group_id=gid)
  THEN RAISE EXCEPTION 'Admission unavailable' USING errcode='42501';END IF;
  SELECT y.* INTO STRICT w FROM tw_identity.workflow_admissions x JOIN tw_identity.workflow_versions y USING(org_id,group_id,version)
   WHERE x.org_id=org AND x.group_id=gid AND y.sealed_at IS NOT NULL;
  IF cardinality(tw_identity.workflow_version_readiness_v1(w,false))<>0 OR (ver IS NOT NULL AND ver<>w.version)
  THEN RAISE EXCEPTION 'Admission unavailable' USING errcode='42501';END IF;
  IF op='applicantAdmission' THEN
   RETURN jsonb_build_object('organizationId',org,'groupId',gid,'version',w.version,'title',w.title,
    'canStart',NOT EXISTS(SELECT 1 FROM tw_identity.workflow_applications a JOIN tw_identity.workflow_visits t ON (t.org_id,t.application_id)=(a.org_id,a.id) WHERE a.org_id=org AND a.applicant_id=auth.uid() AND t.group_id=gid));
  ELSIF op='applicantStart' THEN
   RETURN tw_identity.workflow_start(org,gid,ver,(q->>'requestKey')::uuid);
  ELSE
   result:=tw_identity.workflow_group_guide(org,gid,ver);
   IF result IS NULL OR octet_length(result::text)>1048576 THEN RAISE EXCEPTION 'Guide unavailable';END IF;
   RETURN result;
  END IF;
 ELSIF op IN ('applicantSave','applicantSubmit') THEN
  IF jsonb_typeof(q->'answers') IS DISTINCT FROM 'object' OR octet_length((q->'answers')::text)>12000 THEN RAISE EXCEPTION 'Invalid answers';END IF;
  v:=tw_identity.workflow_visit_context(org,gid,app,vid,'applicant');
  PERFORM 1 FROM tw_identity.workflow_step_instances WHERE visit_id=v.id AND id=sid AND revision=(q->>'stepRevision')::integer FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Step revision conflict' USING errcode='40001';END IF;
  RETURN tw_identity.workflow_save_submission(org,gid,app,vid,sid,uid,(q->>'visitRevision')::integer,(q->>'submissionRevision')::integer,q->'answers',op='applicantSubmit');
 ELSIF op='applicantJourneys' THEN
  result:=tw_identity.workflow_my_journeys(org,(q->>'after')::uuid,lim);
 ELSIF op='applicantVisits' THEN
  result:=tw_identity.workflow_my_visits(org,app,(q->>'after')::integer,lim);
 ELSIF op='applicantSteps' THEN
  result:=tw_identity.workflow_visit_steps(org,gid,app,vid,'applicant',(q->>'after')::integer,lim);
 ELSIF op='applicantUnits' THEN
  result:=tw_identity.workflow_step_units(org,gid,app,vid,sid,'applicant',(q->>'after')::uuid,lim);
 ELSIF op='applicantUnitDetail' THEN
  IF (q->>'history')::boolean THEN result:=tw_identity.workflow_history_unit_detail(org,gid,app,vid,sid,uid,'applicant');
  ELSE result:=tw_identity.workflow_unit_detail(org,gid,app,vid,sid,uid,'applicant');END IF;
 ELSE RAISE EXCEPTION 'Invalid applicant operation';END IF;
 IF result IS NULL OR octet_length(result::text)>CASE WHEN op='applicantUnitDetail' THEN 1048576 ELSE 65536 END THEN RAISE EXCEPTION 'Projection unavailable';END IF;
 RETURN result;
END $f$;
REVOKE ALL ON FUNCTION tw_identity.workflow_applicant_command_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE OR REPLACE FUNCTION tw_attachment_http_private.authorize_workflow_storage_call_v1(p_expected_operation text, p_envelope text, p_signature text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 key_bytes bytea; expected_mac bytea; supplied_mac bytea; delta integer:=0; i integer;
 e jsonb; actor_id uuid; session_id text; proof_nonce uuid; expires bigint; ts bigint;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'iss' IS DISTINCT FROM 'https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'
 OR auth.jwt()->'aud' IS DISTINCT FROM '"authenticated"'::jsonb
 OR auth.jwt()->'is_anonymous' IS DISTINCT FROM 'false'::jsonb
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['workflow.claim','workflow.spend','workflow.observe','workflow.storedTarget','workflow.publish','workflow.receipt','workflow.resolveDestination','workflow.reserve','workflow.page','workflow.downloadTarget','workflow.receiptLookup','workflow.cancel','workflow.reservationPage','workflow.multipartDiscover','workflow.multipartClaim','workflow.multipartWork','workflow.multipartSpend','workflow.multipartObserve','workflow.multipartStoredTarget','workflow.multipartPublish','workflow.recoveryApprove','workflow.recoveryOpen','workflow.recoveryObserve','workflow.removalApprove','workflow.removalTarget','workflow.removalSpend','workflow.removalTerminal','workflow.recoveryJobs','workflow.recoveryRenew','workflow.removalRenew','workflow.recoveryRecheckApprove','workflow.recoveryRecheckOpen','workflow.recoveryRecheckObserve','workflow.removalEvidence','workflow.removalSettle','workflow.detach','workflow.retireClosed','workflow.closedReservationPage','workflow.retireUnspent','workflow.admissionReadiness','workflow.admissionConfigure','workflow.ownerVersions','workflow.ownerDestinations','workflow.ownerIncomingRoutes','workflow.ownerPublish','workflow.ownerAcceptRoute','workflow.ownerVersionDetail','workflow.ownerRouteTargets','workflow.ownerAllIncomingRoutes','workflow.applicantAdmission','workflow.applicantStart','workflow.applicantSave','workflow.applicantSubmit','workflow.applicantJourneys','workflow.applicantVisits','workflow.applicantSteps','workflow.applicantUnits','workflow.applicantUnitDetail','workflow.applicantGuide'])
 OR p_envelope IS NULL OR octet_length(p_envelope) NOT BETWEEN 1 AND (CASE WHEN p_expected_operation='workflow.ownerPublish' THEN 1052672 ELSE 16384 END)
 OR p_signature IS NULL OR p_signature!~'^[a-f0-9]{64}$'
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 actor_id:=tw_identity.actor();
 session_id:=auth.jwt()->>'session_id';
 IF session_id IS NULL OR session_id!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR NOT EXISTS(SELECT 1 FROM tw_identity.principals p WHERE p.id=actor_id AND p.state='active')
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry r WHERE r.subject=actor_id)
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 SELECT k.key_material INTO key_bytes FROM tw_attachment_http_private.user_storage_proof_key k WHERE singleton;
 IF key_bytes IS NULL THEN RAISE EXCEPTION 'Storage authorization unavailable' USING errcode='42501';END IF;
 expected_mac:=extensions.hmac(convert_to('talaworks-workflow-storage-proof-v1'||chr(10)||p_envelope,'UTF8'),key_bytes,'sha256');
 supplied_mac:=decode(p_signature,'hex');
 FOR i IN 0..31 LOOP
  delta:=delta | (get_byte(expected_mac,i) # get_byte(supplied_mac,i));
 END LOOP;
 IF delta<>0 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 e:=p_envelope::jsonb;
 IF jsonb_typeof(e) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e) k) IS DISTINCT FROM 'actorId,expiresAt,nonce,operation,payload,sessionId,version'
 OR e->'version' IS DISTINCT FROM '1'::jsonb
 OR e->'actorId' IS DISTINCT FROM to_jsonb(actor_id::text)
 OR e->'sessionId' IS DISTINCT FROM to_jsonb(session_id)
 OR e->'operation' IS DISTINCT FROM to_jsonb(p_expected_operation)
 OR jsonb_typeof(e->'payload') IS DISTINCT FROM 'object'
 OR (e->'payload') ?| ARRAY['p_actor','p_session']
 OR jsonb_typeof(e->'nonce') IS DISTINCT FROM 'string'
 OR e->>'nonce'!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR jsonb_typeof(e->'expiresAt') IS DISTINCT FROM 'number'
 OR e->>'expiresAt'!~'^[1-9][0-9]{0,11}$'
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 expires:=(e->>'expiresAt')::bigint; proof_nonce:=(e->>'nonce')::uuid;
 IF expires<=ts OR expires>ts+60 THEN RAISE EXCEPTION 'Storage authorization expired' USING errcode='42501';END IF;
 -- Bounded removal of expired nonces only; no file/attempt/quota release.
 DELETE FROM tw_attachment_http_private.user_storage_proof_nonce n
 WHERE n.nonce IN (SELECT x.nonce FROM tw_attachment_http_private.user_storage_proof_nonce x
 WHERE x.expires_at<=ts ORDER BY x.expires_at,x.nonce LIMIT 64 FOR UPDATE SKIP LOCKED);
 INSERT INTO tw_attachment_http_private.user_storage_proof_nonce(nonce,expires_at) VALUES(proof_nonce,expires) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'Storage authorization replay denied' USING errcode='42501';END IF;
 RETURN e;
END $function$
;















CREATE OR REPLACE FUNCTION tw_attachment_http_private.dispatch_workflow_storage_v1(p_operation text,p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $dispatch$
DECLARE e jsonb;v jsonb;expected text;prior_context text;result jsonb;
BEGIN
 -- Even valid proof is not permission to activate this candidate.
 IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND CASE WHEN p_operation IN ('workflow.applicantAdmission','workflow.applicantStart','workflow.applicantSave','workflow.applicantSubmit','workflow.applicantJourneys','workflow.applicantVisits','workflow.applicantSteps','workflow.applicantUnits','workflow.applicantUnitDetail','workflow.applicantGuide') THEN workflow_applicant_serving_enabled WHEN p_operation IN ('workflow.ownerVersions','workflow.ownerDestinations','workflow.ownerIncomingRoutes','workflow.ownerPublish','workflow.ownerAcceptRoute','workflow.ownerVersionDetail','workflow.ownerRouteTargets','workflow.ownerAllIncomingRoutes') THEN workflow_owner_serving_enabled WHEN p_operation IN ('workflow.admissionReadiness','workflow.admissionConfigure') THEN workflow_admission_configuration_enabled WHEN p_operation IN ('workflow.page','workflow.downloadTarget') THEN workflow_attachment_reads_enabled WHEN p_operation IN ('workflow.detach','workflow.retireClosed','workflow.closedReservationPage','workflow.retireUnspent') THEN workflow_attachment_retirement_enabled WHEN p_operation IN ('workflow.cancel','workflow.reservationPage') THEN workflow_attachment_cancellation_enabled WHEN p_operation IN ('workflow.recoveryApprove','workflow.recoveryOpen','workflow.recoveryObserve','workflow.recoveryJobs','workflow.recoveryRenew','workflow.recoveryRecheckApprove','workflow.recoveryRecheckOpen','workflow.recoveryRecheckObserve') THEN workflow_attachment_recovery_enabled WHEN p_operation IN ('workflow.removalApprove','workflow.removalTarget','workflow.removalSpend','workflow.removalTerminal','workflow.removalRenew','workflow.removalEvidence','workflow.removalSettle') THEN workflow_attachment_recovery_enabled AND workflow_attachment_removal_enabled WHEN p_operation IN ('workflow.multipartDiscover','workflow.multipartClaim','workflow.multipartWork','workflow.multipartSpend','workflow.multipartObserve','workflow.multipartStoredTarget','workflow.multipartPublish') THEN workflow_attachment_multipart_enabled AND workflow_attachment_transfers_enabled WHEN p_operation='workflow.reserve' THEN workflow_attachment_reservations_enabled AND workflow_attachment_ownership_enabled AND workflow_attachment_transfers_enabled ELSE workflow_attachment_transfers_enabled END)
 THEN RAISE EXCEPTION 'Workflow storage unavailable' USING errcode='42501';END IF;
 prior_context:=current_setting('tw.user_storage_context',true);
 e:=tw_attachment_http_private.begin_workflow_storage_call_v1(p_operation,p_envelope,p_signature);
 v:=e->'payload';
 expected:=CASE p_operation
  WHEN 'workflow.applicantAdmission' THEN 'p_request'
  WHEN 'workflow.applicantStart' THEN 'p_request'
  WHEN 'workflow.applicantSave' THEN 'p_request'
  WHEN 'workflow.applicantSubmit' THEN 'p_request'
  WHEN 'workflow.applicantJourneys' THEN 'p_request'
  WHEN 'workflow.applicantVisits' THEN 'p_request'
  WHEN 'workflow.applicantSteps' THEN 'p_request'
  WHEN 'workflow.applicantUnits' THEN 'p_request'
  WHEN 'workflow.applicantUnitDetail' THEN 'p_request'
  WHEN 'workflow.applicantGuide' THEN 'p_request'
  WHEN 'workflow.ownerVersionDetail' THEN 'p_request'
  WHEN 'workflow.ownerRouteTargets' THEN 'p_request'
  WHEN 'workflow.ownerAllIncomingRoutes' THEN 'p_request'
  WHEN 'workflow.ownerVersions' THEN 'p_request'
  WHEN 'workflow.ownerDestinations' THEN 'p_request'
  WHEN 'workflow.ownerIncomingRoutes' THEN 'p_request'
  WHEN 'workflow.ownerPublish' THEN 'p_request'
  WHEN 'workflow.ownerAcceptRoute' THEN 'p_request'
  WHEN 'workflow.admissionReadiness' THEN 'p_request'
  WHEN 'workflow.admissionConfigure' THEN 'p_request'
  WHEN 'workflow.closedReservationPage' THEN 'p_request'
  WHEN 'workflow.retireUnspent' THEN 'p_request'
  WHEN 'workflow.detach' THEN 'p_request'
  WHEN 'workflow.retireClosed' THEN 'p_request'
  WHEN 'workflow.recoveryRecheckApprove' THEN 'p_request'
  WHEN 'workflow.recoveryRecheckOpen' THEN 'p_request'
  WHEN 'workflow.recoveryRecheckObserve' THEN 'p_request'
  WHEN 'workflow.removalEvidence' THEN 'p_request'
  WHEN 'workflow.removalSettle' THEN 'p_request'
  WHEN 'workflow.recoveryJobs' THEN 'p_request'
  WHEN 'workflow.recoveryRenew' THEN 'p_request'
  WHEN 'workflow.removalRenew' THEN 'p_request'
  WHEN 'workflow.removalApprove' THEN 'p_request'
  WHEN 'workflow.removalTarget' THEN 'p_request'
  WHEN 'workflow.removalSpend' THEN 'p_request'
  WHEN 'workflow.removalTerminal' THEN 'p_request'
  WHEN 'workflow.recoveryApprove' THEN 'p_request'
  WHEN 'workflow.recoveryOpen' THEN 'p_request'
  WHEN 'workflow.recoveryObserve' THEN 'p_request'
  WHEN 'workflow.multipartDiscover' THEN 'p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartClaim' THEN 'p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartWork' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartSpend' THEN 'p_attempt,p_destination,p_fingerprint,p_intent,p_mode,p_operation,p_part_sha1,p_part_sha256,p_request,p_sequence'
  WHEN 'workflow.multipartObserve' THEN 'p_attempt,p_destination,p_fingerprint,p_intent,p_mode,p_operation,p_provider,p_request,p_result'
  WHEN 'workflow.multipartStoredTarget' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartPublish' THEN 'p_attempt,p_bytes,p_destination,p_fingerprint,p_generation,p_mime,p_mode,p_request,p_sha256'
  WHEN 'workflow.cancel' THEN 'p_request'
  WHEN 'workflow.reservationPage' THEN 'p_after,p_limit,p_request'
  WHEN 'workflow.reserve' THEN 'p_request'
  WHEN 'workflow.page' THEN 'p_after,p_limit,p_request'
  WHEN 'workflow.downloadTarget' THEN 'p_attachment,p_request'
  WHEN 'workflow.receiptLookup' THEN 'p_request'
  WHEN 'workflow.resolveDestination' THEN 'p_request'
  WHEN 'workflow.claim' THEN 'p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.spend' THEN 'p_attempt,p_destination,p_fingerprint,p_intent,p_mode,p_operation,p_request'
  WHEN 'workflow.observe' THEN 'p_attempt,p_destination,p_fingerprint,p_generation,p_intent,p_mode,p_operation,p_request,p_result'
  WHEN 'workflow.storedTarget' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.publish' THEN 'p_attempt,p_bytes,p_destination,p_fingerprint,p_generation,p_mime,p_mode,p_request,p_sha256'
  WHEN 'workflow.receipt' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  ELSE NULL END;
 IF expected IS NULL OR (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(v) k) IS DISTINCT FROM expected
 OR EXISTS(SELECT 1 FROM jsonb_each(v) j WHERE CASE WHEN j.key='p_request' THEN jsonb_typeof(j.value)<>'object' WHEN j.key IN ('p_bytes','p_limit','p_sequence') THEN jsonb_typeof(j.value)<>'number' WHEN j.key IN ('p_after','p_part_sha1','p_part_sha256') THEN jsonb_typeof(j.value) NOT IN ('string','null') ELSE jsonb_typeof(j.value)<>'string' END)
 THEN RAISE EXCEPTION 'Invalid workflow proof payload' USING errcode='42501';END IF;
 CASE p_operation
  WHEN 'workflow.applicantAdmission' THEN result:=tw_identity.workflow_applicant_command_v1('applicantAdmission',v->'p_request');
  WHEN 'workflow.applicantStart' THEN result:=tw_identity.workflow_applicant_command_v1('applicantStart',v->'p_request');
  WHEN 'workflow.applicantSave' THEN result:=tw_identity.workflow_applicant_command_v1('applicantSave',v->'p_request');
  WHEN 'workflow.applicantSubmit' THEN result:=tw_identity.workflow_applicant_command_v1('applicantSubmit',v->'p_request');
  WHEN 'workflow.applicantJourneys' THEN result:=tw_identity.workflow_applicant_command_v1('applicantJourneys',v->'p_request');
  WHEN 'workflow.applicantVisits' THEN result:=tw_identity.workflow_applicant_command_v1('applicantVisits',v->'p_request');
  WHEN 'workflow.applicantSteps' THEN result:=tw_identity.workflow_applicant_command_v1('applicantSteps',v->'p_request');
  WHEN 'workflow.applicantUnits' THEN result:=tw_identity.workflow_applicant_command_v1('applicantUnits',v->'p_request');
  WHEN 'workflow.applicantUnitDetail' THEN result:=tw_identity.workflow_applicant_command_v1('applicantUnitDetail',v->'p_request');
  WHEN 'workflow.applicantGuide' THEN result:=tw_identity.workflow_applicant_command_v1('applicantGuide',v->'p_request');
  WHEN 'workflow.ownerVersionDetail' THEN result:=tw_identity.workflow_owner_discovery_v1('ownerVersionDetail',v->'p_request');
  WHEN 'workflow.ownerRouteTargets' THEN result:=tw_identity.workflow_owner_discovery_v1('ownerRouteTargets',v->'p_request');
  WHEN 'workflow.ownerAllIncomingRoutes' THEN result:=tw_identity.workflow_owner_discovery_v1('ownerAllIncomingRoutes',v->'p_request');
  WHEN 'workflow.ownerVersions' THEN result:=tw_identity.workflow_owner_command_v1('ownerVersions',v->'p_request');
  WHEN 'workflow.ownerDestinations' THEN result:=tw_identity.workflow_owner_command_v1('ownerDestinations',v->'p_request');
  WHEN 'workflow.ownerIncomingRoutes' THEN result:=tw_identity.workflow_owner_command_v1('ownerIncomingRoutes',v->'p_request');
  WHEN 'workflow.ownerPublish' THEN result:=tw_identity.workflow_owner_command_v1('ownerPublish',v->'p_request');
  WHEN 'workflow.ownerAcceptRoute' THEN result:=tw_identity.workflow_owner_command_v1('ownerAcceptRoute',v->'p_request');
  WHEN 'workflow.admissionReadiness' THEN result:=tw_identity.workflow_owner_admission_v1(v->'p_request',false);
  WHEN 'workflow.admissionConfigure' THEN result:=tw_identity.workflow_owner_admission_v1(v->'p_request',true);
  WHEN 'workflow.closedReservationPage' THEN result:=tw_identity.workflow_closed_reservation_page_v1(v->'p_request');
  WHEN 'workflow.retireUnspent' THEN result:=tw_identity.workflow_retire_unspent_v1(v->'p_request');
  WHEN 'workflow.detach' THEN result:=tw_identity.workflow_detach_draft_attachment_v1(v->'p_request');
  WHEN 'workflow.retireClosed' THEN result:=tw_identity.workflow_retire_closed_reservation_v1(v->'p_request');
  WHEN 'workflow.recoveryRecheckApprove' THEN result:=tw_identity.workflow_recovery_recheck_approve_v1(v->'p_request');
  WHEN 'workflow.recoveryRecheckOpen' THEN result:=tw_identity.workflow_recovery_recheck_open_v1(v->'p_request');
  WHEN 'workflow.recoveryRecheckObserve' THEN result:=to_jsonb(tw_identity.workflow_recovery_recheck_observe_v1(v->'p_request'));
  WHEN 'workflow.removalEvidence' THEN result:=tw_identity.workflow_removal_evidence_command_v1(v->'p_request');
  WHEN 'workflow.removalSettle' THEN result:=tw_identity.workflow_removal_settle_evidence_v1(v->'p_request');
  WHEN 'workflow.recoveryJobs' THEN result:=tw_identity.workflow_recovery_jobs_page_v1(v->'p_request');
  WHEN 'workflow.recoveryRenew' THEN result:=tw_identity.workflow_recovery_renew_v1('inspection',v->'p_request');
  WHEN 'workflow.removalRenew' THEN result:=tw_identity.workflow_recovery_renew_v1('removal',v->'p_request');
  WHEN 'workflow.removalApprove' THEN result:=tw_identity.workflow_signed_removal_v1('removalApprove',v->'p_request');
  WHEN 'workflow.removalTarget' THEN result:=tw_identity.workflow_signed_removal_v1('removalTarget',v->'p_request');
  WHEN 'workflow.removalSpend' THEN result:=tw_identity.workflow_signed_removal_v1('removalSpend',v->'p_request');
  WHEN 'workflow.removalTerminal' THEN result:=tw_identity.workflow_signed_removal_v1('removalTerminal',v->'p_request');
  WHEN 'workflow.recoveryApprove' THEN result:=tw_identity.workflow_recovery_approve_v1(v->'p_request');
  WHEN 'workflow.recoveryOpen' THEN result:=tw_identity.workflow_recovery_open_v1(v->'p_request');
  WHEN 'workflow.recoveryObserve' THEN result:=to_jsonb(tw_identity.workflow_recovery_observe_v1(v->'p_request'));
  WHEN 'workflow.multipartDiscover' THEN result:=tw_identity.workflow_multipart_discover_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint');
  WHEN 'workflow.multipartClaim' THEN result:=tw_identity.workflow_multipart_claim_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint');
  WHEN 'workflow.multipartWork' THEN result:=tw_identity.workflow_multipart_work_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  WHEN 'workflow.multipartSpend' THEN result:=to_jsonb(tw_identity.workflow_multipart_spend_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,(v->>'p_sequence')::integer,v->>'p_intent',v->>'p_part_sha1',v->>'p_part_sha256'));
  WHEN 'workflow.multipartObserve' THEN result:=to_jsonb(tw_identity.workflow_multipart_observe_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,v->>'p_intent',v->>'p_provider',v->>'p_result'));
  WHEN 'workflow.multipartStoredTarget' THEN result:=tw_identity.workflow_multipart_stored_target_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  WHEN 'workflow.multipartPublish' THEN result:=tw_identity.workflow_multipart_publish_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,v->>'p_generation',(v->>'p_bytes')::bigint,v->>'p_sha256',v->>'p_mime');
  WHEN 'workflow.cancel' THEN result:=tw_identity.workflow_cancel_unclaimed_v1(v->'p_request');
  WHEN 'workflow.reservationPage' THEN result:=tw_identity.workflow_reservation_page_v1(v->'p_request',(v->>'p_after')::uuid,(v->>'p_limit')::integer);
  WHEN 'workflow.reserve' THEN result:=tw_identity.workflow_signed_reserve_v1(v->'p_request');
  WHEN 'workflow.page' THEN result:=tw_identity.workflow_signed_read_v1(v->'p_request',(v->>'p_after')::uuid,(v->>'p_limit')::integer,NULL::uuid);
  WHEN 'workflow.downloadTarget' THEN result:=tw_identity.workflow_signed_read_v1(v->'p_request',NULL::uuid,NULL::integer,(v->>'p_attachment')::uuid);
  WHEN 'workflow.receiptLookup' THEN result:=tw_identity.workflow_signed_receipt_lookup_v1(v->'p_request');
  WHEN 'workflow.resolveDestination' THEN result:=tw_identity.workflow_private_resolve_destination_v1(v->'p_request');
  WHEN 'workflow.claim' THEN result:=tw_identity.workflow_private_claim_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint');
  WHEN 'workflow.spend' THEN result:=to_jsonb(tw_identity.workflow_private_spend_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,v->>'p_intent'));
  WHEN 'workflow.observe' THEN result:=to_jsonb(tw_identity.workflow_private_observe_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,v->>'p_intent',v->>'p_generation',v->>'p_result'));
  WHEN 'workflow.storedTarget' THEN result:=tw_identity.workflow_private_stored_target_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  WHEN 'workflow.publish' THEN result:=tw_identity.workflow_private_publish_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,v->>'p_generation',(v->>'p_bytes')::bigint,v->>'p_sha256',v->>'p_mime');
  WHEN 'workflow.receipt' THEN result:=tw_identity.workflow_private_publication_receipt_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  ELSE RAISE EXCEPTION 'Workflow operation denied' USING errcode='42501';
 END CASE;
 PERFORM set_config('tw.user_storage_context',coalesce(prior_context,''),true);
 RETURN result;
END $dispatch$;














COMMIT;
