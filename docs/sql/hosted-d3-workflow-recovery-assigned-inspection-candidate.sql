-- Inactive D3 assigned operator inspection candidate. No new grants or activation.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $guard$ BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g WHERE singleton
  AND NOT workflow_owner_serving_enabled AND NOT workflow_attachment_recovery_enabled AND NOT workflow_attachment_removal_enabled
  AND NOT EXISTS(SELECT 1 FROM jsonb_each(to_jsonb(g)) e WHERE e.key ~ '^workflow_.*_enabled$' AND e.value IS DISTINCT FROM 'false'::jsonb))
 OR to_regprocedure('tw_identity.workflow_recovery_candidates_v1(jsonb)') IS NULL
 OR to_regprocedure('tw_identity.workflow_recovery_operators_page_v1(jsonb)') IS NULL
 THEN RAISE EXCEPTION 'Inactive recovery discovery prerequisites required'; END IF;
END $guard$;
CREATE FUNCTION tw_identity.workflow_recovery_assigned_jobs_page_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $page$
DECLARE v_actor uuid:=tw_identity.actor();org uuid;result jsonb;
BEGIN
 IF v_actor IS NULL OR v_actor IS DISTINCT FROM auth.uid()
 OR tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_recovery_enabled)
 OR NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['after','limit','organizationId']),false)
 OR NOT coalesce(tw_identity.workflow_uuid(q->'organizationId'),false)
 OR NOT coalesce(q->'after'='null'::jsonb OR tw_identity.workflow_uuid(q->'after'),false)
 OR NOT coalesce(tw_identity.workflow_integer(q->'limit',1,10),false)
 THEN RAISE EXCEPTION 'Assigned recovery page denied' USING errcode='42501';END IF;
 org:=(q->>'organizationId')::uuid;
 -- Hold the organization and caller membership/principal stable across the
 -- existing projection, so a concurrent ownership transfer cannot turn
 -- this operator-only request into the broader owner page.
 PERFORM 1 FROM tw_identity.organizations z JOIN tw_identity.memberships m ON m.org_id=z.id AND m.principal_id=v_actor
 JOIN tw_identity.principals p ON p.id=m.principal_id
 WHERE z.id=org AND z.status='active' AND z.owner_id<>v_actor AND m.status='active' AND p.state='active'
 FOR SHARE OF z,m,p;
 IF NOT FOUND THEN RAISE EXCEPTION 'Assigned recovery page denied' USING errcode='42501';END IF;
 result:=tw_identity.workflow_recovery_jobs_page_v1(q);
 -- That page restricts nonowners to the designated operator, original
 -- current owner, exact group role and step access. Fail closed on drift.
 IF result IS NULL OR result->>'organizationId' IS DISTINCT FROM org::text OR jsonb_typeof(result->'items') IS DISTINCT FROM 'array'
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(result->'items') AS item WHERE NOT coalesce(tw_identity.workflow_uuid(item->'jobId'),false)
 OR item->'canRenew' IS DISTINCT FROM 'false'::jsonb OR item->>'status' IS NOT DISTINCT FROM 'awaiting-approval-held')
 THEN RAISE EXCEPTION 'Assigned recovery projection denied' USING errcode='42501';END IF;
 RETURN result;
END $page$;
REVOKE ALL ON FUNCTION tw_identity.workflow_recovery_assigned_jobs_page_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;

-- Fix exact expected key ordering for original inspection open and observation.
-- Preserve one-shot opening, session binding, proof and evidence validation.
CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_open_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $open$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_attachment_attempts_v1%rowtype;op jsonb;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['assertionId','jobId']),false) THEN RAISE EXCEPTION 'Invalid recovery scope';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=(q->>'jobId')::uuid FOR UPDATE;
 IF j.operator_id IS DISTINCT FROM tw_identity.actor() OR tw_identity.workflow_recovery_effective_expiry_v1(j.job_id,'inspection',j.expires_at)<=clock_timestamp() THEN RAISE EXCEPTION 'Recovery operator denied';END IF;
 r:=tw_identity.workflow_recovery_scope_v1(j.attempt_id,j.approved_by,j.operator_id);
 SELECT * INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1 WHERE attempt_id=j.attempt_id;
 op:=tw_identity.workflow_recovery_pending_v1(a.attempt_id);
 IF (op->>'operationId',op->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest) THEN RAISE EXCEPTION 'Recovery operation changed';END IF;
 INSERT INTO tw_identity.workflow_recovery_opens_v1(job_id,org_id,operator_id,operator_session,assertion_id)
 VALUES(j.job_id,j.org_id,j.operator_id,(auth.jwt()->>'session_id')::uuid,(q->>'assertionId')::uuid);
 RETURN jsonb_build_object('jobId',j.job_id,'attemptId',a.attempt_id,'reservationId',r.id,'objectId',r.object_id,
 'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,'kind',a.transfer_kind,
 'bytes',r.expected_bytes,'sha256',r.expected_sha256,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint,
 'jobExpiresAt',floor(extract(epoch from tw_identity.workflow_recovery_effective_expiry_v1(j.job_id,'inspection',j.expires_at))*1000)::bigint,'partBytes',a.part_bytes,'partCount',a.part_count,'operation',op);
END $open$;

CREATE OR REPLACE FUNCTION tw_identity.workflow_recovery_observe_v1(q jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $observe$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;o tw_identity.workflow_recovery_opens_v1%rowtype;
 r tw_identity.workflow_attachment_reservations%rowtype;op jsonb;provider text;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['assertionId','evidenceDigest','intentDigest','jobId','operationId','providerId']),false)
 THEN RAISE EXCEPTION 'Invalid recovery evidence';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=(q->>'jobId')::uuid FOR UPDATE;
 SELECT * INTO STRICT o FROM tw_identity.workflow_recovery_opens_v1 WHERE job_id=j.job_id;
 IF j.operator_id IS DISTINCT FROM tw_identity.actor() OR o.operator_session::text IS DISTINCT FROM auth.jwt()->>'session_id'
 OR o.assertion_id::text IS DISTINCT FROM q->>'assertionId' OR tw_identity.workflow_recovery_effective_expiry_v1(j.job_id,'inspection',j.expires_at)<=clock_timestamp() THEN RAISE EXCEPTION 'Recovery assertion denied';END IF;
 r:=tw_identity.workflow_recovery_scope_v1(j.attempt_id,j.approved_by,j.operator_id);
 op:=tw_identity.workflow_recovery_pending_v1(j.attempt_id);provider:=q->>'providerId';
 IF (op->>'operationId',op->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR (q->>'operationId',q->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR provider IS NULL OR provider!~'^[A-Za-z0-9._-]{1,512}$' OR q->>'evidenceDigest' IS NULL OR q->>'evidenceDigest'!~'^[a-f0-9]{64}$'
 OR (op->>'action' IN ('part','finish') AND provider IS DISTINCT FROM op->>'providerId')
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_operation_v1 k WHERE k.attempt_id=j.attempt_id AND k.operation_id=j.operation_id AND k.acknowledged_provider IS NOT NULL AND k.acknowledged_provider IS DISTINCT FROM provider)
 THEN RAISE EXCEPTION 'Recovery evidence conflict';END IF;
 INSERT INTO tw_identity.storage_generation_identity_v1(destination_id,provider_identifier,d2_attempt_id,workflow_attempt_id)
 VALUES(j.destination_id,provider,NULL,j.attempt_id) ON CONFLICT(destination_id,provider_identifier) DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_generation_identity_v1 WHERE destination_id=j.destination_id AND provider_identifier=provider AND workflow_attempt_id=j.attempt_id AND d2_attempt_id IS NULL)
 THEN RAISE EXCEPTION 'Recovery provider identity collision';END IF;
 INSERT INTO tw_identity.workflow_recovery_evidence_v1(job_id,org_id,operator_id,operator_session,assertion_id,operation_id,intent_digest,provider_id,evidence_digest)
 VALUES(j.job_id,j.org_id,o.operator_id,o.operator_session,o.assertion_id,j.operation_id,j.intent_digest,provider,q->>'evidenceDigest');
 RETURN true;
END $observe$;

-- Extend the existing signed inventory only.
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
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['workflow.claim','workflow.spend','workflow.observe','workflow.storedTarget','workflow.publish','workflow.receipt','workflow.resolveDestination','workflow.reserve','workflow.page','workflow.downloadTarget','workflow.receiptLookup','workflow.cancel','workflow.reservationPage','workflow.multipartDiscover','workflow.multipartClaim','workflow.multipartWork','workflow.multipartSpend','workflow.multipartObserve','workflow.multipartStoredTarget','workflow.multipartPublish','workflow.recoveryApprove','workflow.recoveryOpen','workflow.recoveryObserve','workflow.removalApprove','workflow.removalTarget','workflow.removalSpend','workflow.removalTerminal','workflow.recoveryOperators','workflow.recoveryAssignedJobs','workflow.recoveryJobs','workflow.recoveryCandidates','workflow.recoveryRenew','workflow.removalRenew','workflow.recoveryRecheckApprove','workflow.recoveryRecheckOpen','workflow.recoveryRecheckObserve','workflow.removalEvidence','workflow.removalSettle','workflow.detach','workflow.retireClosed','workflow.closedReservationPage','workflow.retireUnspent','workflow.admissionReadiness','workflow.admissionConfigure','workflow.ownerVersions','workflow.ownerDestinations','workflow.ownerIncomingRoutes','workflow.ownerPublish','workflow.ownerAcceptRoute','workflow.ownerVersionDetail','workflow.ownerRouteTargets','workflow.ownerAllIncomingRoutes','workflow.applicantAdmission','workflow.applicantStart','workflow.applicantSave','workflow.applicantSubmit','workflow.applicantJourneys','workflow.applicantVisits','workflow.applicantSteps','workflow.applicantUnits','workflow.applicantUnitDetail','workflow.applicantGuide','workflow.staffVisits','workflow.staffSteps','workflow.staffUnits','workflow.staffUnitDetail','workflow.staffTemplates','workflow.staffRequestAdditional','workflow.staffAccept','workflow.staffRoutes','workflow.staffTransition','workflow.applicantChatPage','workflow.applicantChatSend','workflow.staffChatPage','workflow.staffChatSend','workflow.ownerAssignmentRoster','workflow.ownerAssignmentDetail','workflow.ownerAssignmentSet'])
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
 IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND CASE WHEN p_operation IN ('workflow.applicantChatPage','workflow.applicantChatSend') THEN workflow_applicant_serving_enabled AND workflow_conversation_serving_enabled WHEN p_operation IN ('workflow.staffChatPage','workflow.staffChatSend') THEN workflow_staff_serving_enabled AND workflow_conversation_serving_enabled WHEN p_operation IN ('workflow.ownerAssignmentRoster','workflow.ownerAssignmentDetail','workflow.ownerAssignmentSet') THEN workflow_owner_serving_enabled AND workflow_assignment_serving_enabled WHEN p_operation IN ('workflow.staffVisits','workflow.staffSteps','workflow.staffUnits','workflow.staffUnitDetail','workflow.staffTemplates','workflow.staffRequestAdditional','workflow.staffAccept','workflow.staffRoutes','workflow.staffTransition') THEN workflow_staff_serving_enabled WHEN p_operation IN ('workflow.applicantAdmission','workflow.applicantStart','workflow.applicantSave','workflow.applicantSubmit','workflow.applicantJourneys','workflow.applicantVisits','workflow.applicantSteps','workflow.applicantUnits','workflow.applicantUnitDetail','workflow.applicantGuide') THEN workflow_applicant_serving_enabled WHEN p_operation IN ('workflow.ownerVersions','workflow.ownerDestinations','workflow.ownerIncomingRoutes','workflow.ownerPublish','workflow.ownerAcceptRoute','workflow.ownerVersionDetail','workflow.ownerRouteTargets','workflow.ownerAllIncomingRoutes') THEN workflow_owner_serving_enabled WHEN p_operation IN ('workflow.admissionReadiness','workflow.admissionConfigure') THEN workflow_admission_configuration_enabled WHEN p_operation IN ('workflow.page','workflow.downloadTarget') THEN workflow_attachment_reads_enabled WHEN p_operation IN ('workflow.detach','workflow.retireClosed','workflow.closedReservationPage','workflow.retireUnspent') THEN workflow_attachment_retirement_enabled WHEN p_operation IN ('workflow.cancel','workflow.reservationPage') THEN workflow_attachment_cancellation_enabled WHEN p_operation='workflow.recoveryOperators' THEN workflow_owner_serving_enabled AND workflow_attachment_recovery_enabled WHEN p_operation='workflow.recoveryAssignedJobs' THEN workflow_attachment_recovery_enabled WHEN p_operation IN ('workflow.recoveryApprove','workflow.recoveryOpen','workflow.recoveryObserve','workflow.recoveryJobs','workflow.recoveryCandidates','workflow.recoveryRenew','workflow.recoveryRecheckApprove','workflow.recoveryRecheckOpen','workflow.recoveryRecheckObserve') THEN workflow_attachment_recovery_enabled WHEN p_operation IN ('workflow.removalApprove','workflow.removalTarget','workflow.removalSpend','workflow.removalTerminal','workflow.removalRenew','workflow.removalEvidence','workflow.removalSettle') THEN workflow_attachment_recovery_enabled AND workflow_attachment_removal_enabled WHEN p_operation IN ('workflow.multipartDiscover','workflow.multipartClaim','workflow.multipartWork','workflow.multipartSpend','workflow.multipartObserve','workflow.multipartStoredTarget','workflow.multipartPublish') THEN workflow_attachment_multipart_enabled AND workflow_attachment_transfers_enabled WHEN p_operation='workflow.reserve' THEN workflow_attachment_reservations_enabled AND workflow_attachment_ownership_enabled AND workflow_attachment_transfers_enabled ELSE workflow_attachment_transfers_enabled END)
 THEN RAISE EXCEPTION 'Workflow storage unavailable' USING errcode='42501';END IF;
 prior_context:=current_setting('tw.user_storage_context',true);
 e:=tw_attachment_http_private.begin_workflow_storage_call_v1(p_operation,p_envelope,p_signature);
 v:=e->'payload';
 expected:=CASE p_operation
  WHEN 'workflow.applicantChatPage' THEN 'p_request'
  WHEN 'workflow.applicantChatSend' THEN 'p_request'
  WHEN 'workflow.staffChatPage' THEN 'p_request'
  WHEN 'workflow.staffChatSend' THEN 'p_request'
  WHEN 'workflow.ownerAssignmentRoster' THEN 'p_request'
  WHEN 'workflow.ownerAssignmentDetail' THEN 'p_request'
  WHEN 'workflow.ownerAssignmentSet' THEN 'p_request'
  WHEN 'workflow.staffVisits' THEN 'p_request'
  WHEN 'workflow.staffSteps' THEN 'p_request'
  WHEN 'workflow.staffUnits' THEN 'p_request'
  WHEN 'workflow.staffUnitDetail' THEN 'p_request'
  WHEN 'workflow.staffTemplates' THEN 'p_request'
  WHEN 'workflow.staffRequestAdditional' THEN 'p_request'
  WHEN 'workflow.staffAccept' THEN 'p_request'
  WHEN 'workflow.staffRoutes' THEN 'p_request'
  WHEN 'workflow.staffTransition' THEN 'p_request'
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
  WHEN 'workflow.recoveryOperators' THEN 'p_request'
  WHEN 'workflow.recoveryAssignedJobs' THEN 'p_request'
  WHEN 'workflow.recoveryJobs' THEN 'p_request'
  WHEN 'workflow.recoveryCandidates' THEN 'p_request'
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
  WHEN 'workflow.applicantChatPage' THEN result:=tw_identity.workflow_conversation_command_v1('applicantChatPage',v->'p_request');
  WHEN 'workflow.applicantChatSend' THEN result:=tw_identity.workflow_conversation_command_v1('applicantChatSend',v->'p_request');
  WHEN 'workflow.staffChatPage' THEN result:=tw_identity.workflow_conversation_command_v1('staffChatPage',v->'p_request');
  WHEN 'workflow.staffChatSend' THEN result:=tw_identity.workflow_conversation_command_v1('staffChatSend',v->'p_request');
  WHEN 'workflow.ownerAssignmentRoster' THEN result:=tw_identity.workflow_assignment_command_v1('ownerAssignmentRoster',v->'p_request');
  WHEN 'workflow.ownerAssignmentDetail' THEN result:=tw_identity.workflow_assignment_command_v1('ownerAssignmentDetail',v->'p_request');
  WHEN 'workflow.ownerAssignmentSet' THEN result:=tw_identity.workflow_assignment_command_v1('ownerAssignmentSet',v->'p_request');
  WHEN 'workflow.staffVisits' THEN result:=tw_identity.workflow_staff_command_v1('staffVisits',v->'p_request');
  WHEN 'workflow.staffSteps' THEN result:=tw_identity.workflow_staff_command_v1('staffSteps',v->'p_request');
  WHEN 'workflow.staffUnits' THEN result:=tw_identity.workflow_staff_command_v1('staffUnits',v->'p_request');
  WHEN 'workflow.staffUnitDetail' THEN result:=tw_identity.workflow_staff_command_v1('staffUnitDetail',v->'p_request');
  WHEN 'workflow.staffTemplates' THEN result:=tw_identity.workflow_staff_command_v1('staffTemplates',v->'p_request');
  WHEN 'workflow.staffRequestAdditional' THEN result:=tw_identity.workflow_staff_command_v1('staffRequestAdditional',v->'p_request');
  WHEN 'workflow.staffAccept' THEN result:=tw_identity.workflow_staff_command_v1('staffAccept',v->'p_request');
  WHEN 'workflow.staffRoutes' THEN result:=tw_identity.workflow_staff_command_v1('staffRoutes',v->'p_request');
  WHEN 'workflow.staffTransition' THEN result:=tw_identity.workflow_staff_command_v1('staffTransition',v->'p_request');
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
  WHEN 'workflow.recoveryOperators' THEN result:=tw_identity.workflow_recovery_operators_page_v1(v->'p_request');
  WHEN 'workflow.recoveryAssignedJobs' THEN result:=tw_identity.workflow_recovery_assigned_jobs_page_v1(v->'p_request');
  WHEN 'workflow.recoveryJobs' THEN result:=tw_identity.workflow_recovery_jobs_page_v1(v->'p_request');
  WHEN 'workflow.recoveryCandidates' THEN result:=tw_identity.workflow_recovery_candidates_v1(v->'p_request');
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
