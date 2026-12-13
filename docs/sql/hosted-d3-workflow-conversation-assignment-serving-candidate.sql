-- Inactive conversation and owner assignment serving. No grants or activation.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_chat_entries,tw_identity.workflow_step_assignments IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_staff_serving_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_applicant_serving_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 THEN RAISE EXCEPTION 'Inactive conversation prerequisites required';END IF;
END $guard$;
ALTER TABLE tw_identity.data_intake_gate
 ADD COLUMN workflow_conversation_serving_enabled boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT workflow_conversation_serving_review_only_v1 CHECK(NOT workflow_conversation_serving_enabled),
 ADD COLUMN workflow_assignment_serving_enabled boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT workflow_assignment_serving_review_only_v1 CHECK(NOT workflow_assignment_serving_enabled);
CREATE FUNCTION tw_identity.workflow_conversation_command_v1(op text,q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE access_kind text;send boolean;expected text[];k text;org uuid;gid uuid;app uuid;vid uuid;result jsonb;
BEGIN
 access_kind:=CASE WHEN op IN ('applicantChatPage','applicantChatSend') THEN 'applicant' WHEN op IN ('staffChatPage','staffChatSend') THEN 'staff' ELSE NULL END;
 send:=op IN ('applicantChatSend','staffChatSend');
 IF access_kind IS NULL OR tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR tw_identity.actor() IS DISTINCT FROM auth.uid()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_conversation_serving_enabled
 AND CASE WHEN access_kind='applicant' THEN workflow_applicant_serving_enabled ELSE workflow_staff_serving_enabled END)
 THEN RAISE EXCEPTION 'Conversation unavailable' USING errcode='42501';END IF;
 expected:=ARRAY['organizationId','groupId','applicationId','visitId']||CASE WHEN send THEN ARRAY['stepInstanceId','requestKey','body'] ELSE ARRAY['before','limit'] END;
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,expected),false) THEN RAISE EXCEPTION 'Invalid conversation command';END IF;
 FOREACH k IN ARRAY ARRAY['organizationId','groupId','applicationId','visitId','stepInstanceId','requestKey'] LOOP
  IF k=ANY(expected) AND NOT coalesce(tw_identity.workflow_uuid(q->k),false) THEN RAISE EXCEPTION 'Invalid scope';END IF;
 END LOOP;
 org:=(q->>'organizationId')::uuid;gid:=(q->>'groupId')::uuid;app:=(q->>'applicationId')::uuid;vid:=(q->>'visitId')::uuid;
 PERFORM tw_identity.storage_lock_budget_v2();
 IF send THEN
  IF jsonb_typeof(q->'body') IS DISTINCT FROM 'string' OR length(q->>'body')>2000 OR q->>'body' !~ '[^[:space:]]' THEN RAISE EXCEPTION 'Invalid message';END IF;
  result:=tw_identity.workflow_chat_send(org,gid,app,vid,(q->>'stepInstanceId')::uuid,access_kind,(q->>'requestKey')::uuid,q->>'body');
 ELSE
  IF NOT coalesce(tw_identity.workflow_integer(q->'limit',1,10),false) OR NOT (q->'before'='null'::jsonb OR
   (jsonb_typeof(q->'before')='number' AND q->>'before'~'^[1-9][0-9]{0,15}$' AND (q->>'before')::numeric<=9007199254740991))
  THEN RAISE EXCEPTION 'Invalid cursor';END IF;
  result:=tw_identity.workflow_chat_page(org,gid,app,vid,access_kind,(q->>'before')::bigint,(q->>'limit')::integer);
 END IF;
 IF result IS NULL OR octet_length(result::text)>65536 THEN RAISE EXCEPTION 'Conversation projection unavailable';END IF;
 RETURN result;
END $f$;
CREATE FUNCTION tw_identity.workflow_assignment_command_v1(op text,q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a uuid:=tw_identity.actor();org uuid;gid uuid;ver integer;g tw_identity.groups%rowtype;expected text[];selected uuid[];
 lim integer;after_id uuid;x record;items jsonb:='[]';n integer:=0;last_id uuid;more boolean:=false;result jsonb;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR a IS DISTINCT FROM auth.uid()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_owner_serving_enabled AND workflow_assignment_serving_enabled AND workflow_step_assignment_enabled)
 THEN RAISE EXCEPTION 'Assignment unavailable' USING errcode='42501';END IF;
 expected:=CASE op WHEN 'ownerAssignmentRoster' THEN ARRAY['organizationId','groupId','version','after','limit']
 WHEN 'ownerAssignmentDetail' THEN ARRAY['organizationId','groupId','version','principalId']
 WHEN 'ownerAssignmentSet' THEN ARRAY['organizationId','groupId','version','principalId','groupRevision','mode','stepIds','confirm'] ELSE NULL END;
 IF expected IS NULL OR NOT coalesce(tw_identity.workflow_exact_keys(q,expected),false)
 OR NOT coalesce(tw_identity.workflow_uuid(q->'organizationId'),false) OR NOT coalesce(tw_identity.workflow_uuid(q->'groupId'),false)
 OR NOT coalesce(tw_identity.workflow_integer(q->'version',1,2147483647),false) THEN RAISE EXCEPTION 'Invalid assignment command';END IF;
 org:=(q->>'organizationId')::uuid;gid:=(q->>'groupId')::uuid;ver:=(q->>'version')::integer;
 PERFORM tw_identity.storage_lock_budget_v2();
 PERFORM tw_identity.workflow_require_lifecycle();
 PERFORM tw_identity.group_directory_lock(org,a);
 SELECT * INTO STRICT g FROM tw_identity.groups WHERE org_id=org AND id=gid AND status<>'archived' FOR UPDATE;
 IF g.owner_id IS DISTINCT FROM a OR tw_identity.data_staff_role(org,gid,a) IS DISTINCT FROM 'Owner'
 OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_versions WHERE (org_id,group_id,version)=(org,gid,ver) AND sealed_at IS NOT NULL)
 THEN RAISE EXCEPTION 'Assignment unavailable' USING errcode='42501';END IF;
 IF op='ownerAssignmentRoster' THEN
  IF NOT coalesce(tw_identity.workflow_integer(q->'limit',1,10),false) OR NOT (q->'after'='null'::jsonb OR coalesce(tw_identity.workflow_uuid(q->'after'),false)) THEN RAISE EXCEPTION 'Invalid page';END IF;
  lim:=(q->>'limit')::integer;after_id:=(q->>'after')::uuid;
  FOR x IN SELECT gg.principal_id,gg.preset FROM tw_identity.group_grants gg
   WHERE gg.org_id=org AND gg.group_id=gid AND gg.principal_id<>a AND gg.preset IN ('Manager','Processor','Approver')
   AND tw_identity.member_of(org,gg.principal_id) AND (after_id IS NULL OR gg.principal_id>after_id)
   ORDER BY gg.principal_id LIMIT lim+1 LOOP
   IF n=lim THEN more:=true;EXIT;END IF;
   items:=items||jsonb_build_array(jsonb_build_object('principalId',x.principal_id,'role',x.preset));
   n:=n+1;last_id:=x.principal_id;
  END LOOP;
  RETURN jsonb_build_object('groupId',gid,'version',ver,'revision',g.revision,'items',items,'nextAfter',CASE WHEN more THEN last_id ELSE NULL END);
 END IF;
 IF NOT coalesce(tw_identity.workflow_uuid(q->'principalId'),false) THEN RAISE EXCEPTION 'Invalid staff scope';END IF;
 IF op='ownerAssignmentDetail' THEN
  result:=tw_identity.workflow_step_assignment_detail(org,gid,ver,(q->>'principalId')::uuid);
 ELSE
  IF q->'confirm' IS DISTINCT FROM 'true'::jsonb OR NOT coalesce(tw_identity.workflow_integer(q->'groupRevision',1,2147483646),false)
  OR jsonb_typeof(q->'mode') IS DISTINCT FROM 'string' OR q->>'mode' NOT IN ('all','selected')
  OR jsonb_typeof(q->'stepIds') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid assignment';END IF;
  IF jsonb_array_length(q->'stepIds')>128 OR EXISTS(SELECT 1 FROM jsonb_array_elements(q->'stepIds') e WHERE NOT coalesce(tw_identity.workflow_uuid(e),false))
  THEN RAISE EXCEPTION 'Invalid step selection';END IF;
  SELECT coalesce(array_agg(e::uuid),'{}'::uuid[]) INTO selected FROM jsonb_array_elements_text(q->'stepIds') e;
  result:=tw_identity.workflow_set_step_assignment(org,gid,ver,(q->>'principalId')::uuid,(q->>'groupRevision')::integer,q->>'mode',selected);
 END IF;
 IF result IS NULL OR octet_length(result::text)>16384 THEN RAISE EXCEPTION 'Assignment projection unavailable';END IF;
 RETURN result;
END $f$;
REVOKE ALL ON FUNCTION tw_identity.workflow_conversation_command_v1(text,jsonb),tw_identity.workflow_assignment_command_v1(text,jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
-- Owner-only discovery for an exact unapproved, unpublished or explicitly detached recovery attempt.
-- Readiness is advisory. Recovery approval still locks and rechecks the scope.
CREATE FUNCTION tw_identity.workflow_recovery_candidates_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE actor_id uuid:=tw_identity.actor();org uuid;attempt uuid;operation uuid;after_id uuid;lim integer;
 r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_attachment_attempts_v1%rowtype;
 x record;items jsonb:='[]';n integer:=0;last_id uuid;more boolean:=false;
BEGIN
 IF actor_id IS NULL OR actor_id IS DISTINCT FROM auth.uid() OR tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_recovery_enabled)
 OR NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['after','attemptId','limit','operationId','organizationId']),false)
 OR NOT coalesce(tw_identity.workflow_uuid(q->'organizationId'),false) OR NOT coalesce(tw_identity.workflow_uuid(q->'attemptId'),false)
 OR NOT coalesce(tw_identity.workflow_uuid(q->'operationId'),false) OR NOT (q->'after'='null'::jsonb OR coalesce(tw_identity.workflow_uuid(q->'after'),false))
 OR NOT coalesce(tw_identity.workflow_integer(q->'limit',1,10),false)
 THEN RAISE EXCEPTION 'Recovery candidates unavailable' USING errcode='42501';END IF;
 org:=(q->>'organizationId')::uuid;attempt:=(q->>'attemptId')::uuid;operation:=(q->>'operationId')::uuid;after_id:=(q->>'after')::uuid;lim:=(q->>'limit')::integer;
 -- Authenticate ownership before resolving an attempt supplied by the browser.
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id JOIN tw_identity.principals p ON p.id=o.owner_id
 WHERE o.id=org AND o.status='active' AND o.owner_id=actor_id AND m.status='active' AND p.state='active')
 THEN RAISE EXCEPTION 'Recovery candidates unavailable' USING errcode='42501';END IF;
 SELECT * INTO a FROM tw_identity.workflow_attachment_attempts_v1 WHERE attempt_id=attempt AND org_id=org;
 IF NOT FOUND THEN RAISE EXCEPTION 'Recovery candidates unavailable' USING errcode='42501';END IF;
 SELECT * INTO r FROM tw_identity.workflow_attachment_reservations WHERE id=a.reservation_id AND org_id=org;
 IF NOT FOUND OR r.expires_at+interval '120 seconds'>clock_timestamp()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.groups g WHERE g.id=r.group_id AND g.org_id=org AND g.status='active')
 OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_versions v WHERE (v.org_id,v.group_id,v.version)=(org,r.group_id,r.version) AND v.sealed_at IS NOT NULL)
 OR (SELECT count(*) FROM tw_identity.workflow_recovery_operation_v1 k WHERE k.attempt_id=attempt)<>1
 OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_operation_v1 k WHERE k.attempt_id=attempt AND k.operation_id=operation)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_jobs_v1 j WHERE j.attempt_id=attempt)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 p WHERE p.attempt_id=attempt AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_retirements_v1 x WHERE x.reservation_id=p.reservation_id AND x.attachment_id=p.attachment_id AND x.org_id=p.org_id AND x.kind='draft-detached'))
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 c WHERE c.reservation_id=r.id)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_unspent_retirements_v1 u WHERE u.attempt_id=attempt AND u.org_id=org)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_object_identity_v2 i WHERE (i.object_id,i.reservation_kind,i.reservation_id,i.destination_id,i.slot_id)=(r.object_id,'workflow',r.id,r.destination_id,r.field_id))
 OR NOT EXISTS(SELECT 1 FROM tw_identity.database_workflow_transfer_completion_v1 h WHERE h.attempt_id=attempt AND h.org_id=org)
 OR NOT coalesce(tw_identity.runtime_destination_registered(r.destination_id),false)
 OR NOT coalesce(tw_identity.physical_binding_matches(r.destination_id,r.binding_mode,r.binding_fingerprint),false)
 THEN RAISE EXCEPTION 'Recovery candidates unavailable' USING errcode='42501';END IF;
 FOR x IN SELECT m.principal_id,tw_identity.data_staff_role(org,r.group_id,m.principal_id) AS role
 FROM tw_identity.memberships m JOIN tw_identity.principals p ON p.id=m.principal_id
 WHERE m.org_id=org AND m.status='active' AND p.state='active' AND m.principal_id<>actor_id
 AND (after_id IS NULL OR m.principal_id>after_id)
 AND coalesce(tw_identity.data_staff_role(org,r.group_id,m.principal_id) IN ('Owner','Manager'),false)
 AND tw_identity.workflow_staff_step_allowed(org,r.group_id,r.version,r.step_id,m.principal_id) IS TRUE
 ORDER BY m.principal_id LIMIT lim+1
 LOOP
  IF n=lim THEN more:=true;EXIT;END IF;
  items:=items||jsonb_build_array(jsonb_build_object('principalId',x.principal_id,'role',x.role));n:=n+1;last_id:=x.principal_id;
 END LOOP;
 RETURN jsonb_build_object('organizationId',org,'attemptId',attempt,'operationId',operation,'groupId',r.group_id,'items',items,'nextAfter',CASE WHEN more THEN last_id ELSE NULL END);
END $f$;
REVOKE ALL ON FUNCTION tw_identity.workflow_recovery_candidates_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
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
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['workflow.claim','workflow.spend','workflow.observe','workflow.storedTarget','workflow.publish','workflow.receipt','workflow.resolveDestination','workflow.reserve','workflow.page','workflow.downloadTarget','workflow.receiptLookup','workflow.cancel','workflow.reservationPage','workflow.multipartDiscover','workflow.multipartClaim','workflow.multipartWork','workflow.multipartSpend','workflow.multipartObserve','workflow.multipartStoredTarget','workflow.multipartPublish','workflow.recoveryApprove','workflow.recoveryOpen','workflow.recoveryObserve','workflow.removalApprove','workflow.removalTarget','workflow.removalSpend','workflow.removalTerminal','workflow.recoveryJobs','workflow.recoveryCandidates','workflow.recoveryRenew','workflow.removalRenew','workflow.recoveryRecheckApprove','workflow.recoveryRecheckOpen','workflow.recoveryRecheckObserve','workflow.removalEvidence','workflow.removalSettle','workflow.detach','workflow.retireClosed','workflow.closedReservationPage','workflow.retireUnspent','workflow.admissionReadiness','workflow.admissionConfigure','workflow.ownerVersions','workflow.ownerDestinations','workflow.ownerIncomingRoutes','workflow.ownerPublish','workflow.ownerAcceptRoute','workflow.ownerVersionDetail','workflow.ownerRouteTargets','workflow.ownerAllIncomingRoutes','workflow.applicantAdmission','workflow.applicantStart','workflow.applicantSave','workflow.applicantSubmit','workflow.applicantJourneys','workflow.applicantVisits','workflow.applicantSteps','workflow.applicantUnits','workflow.applicantUnitDetail','workflow.applicantGuide','workflow.staffVisits','workflow.staffSteps','workflow.staffUnits','workflow.staffUnitDetail','workflow.staffTemplates','workflow.staffRequestAdditional','workflow.staffAccept','workflow.staffRoutes','workflow.staffTransition','workflow.applicantChatPage','workflow.applicantChatSend','workflow.staffChatPage','workflow.staffChatSend','workflow.ownerAssignmentRoster','workflow.ownerAssignmentDetail','workflow.ownerAssignmentSet'])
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
 IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND CASE WHEN p_operation IN ('workflow.applicantChatPage','workflow.applicantChatSend') THEN workflow_applicant_serving_enabled AND workflow_conversation_serving_enabled WHEN p_operation IN ('workflow.staffChatPage','workflow.staffChatSend') THEN workflow_staff_serving_enabled AND workflow_conversation_serving_enabled WHEN p_operation IN ('workflow.ownerAssignmentRoster','workflow.ownerAssignmentDetail','workflow.ownerAssignmentSet') THEN workflow_owner_serving_enabled AND workflow_assignment_serving_enabled WHEN p_operation IN ('workflow.staffVisits','workflow.staffSteps','workflow.staffUnits','workflow.staffUnitDetail','workflow.staffTemplates','workflow.staffRequestAdditional','workflow.staffAccept','workflow.staffRoutes','workflow.staffTransition') THEN workflow_staff_serving_enabled WHEN p_operation IN ('workflow.applicantAdmission','workflow.applicantStart','workflow.applicantSave','workflow.applicantSubmit','workflow.applicantJourneys','workflow.applicantVisits','workflow.applicantSteps','workflow.applicantUnits','workflow.applicantUnitDetail','workflow.applicantGuide') THEN workflow_applicant_serving_enabled WHEN p_operation IN ('workflow.ownerVersions','workflow.ownerDestinations','workflow.ownerIncomingRoutes','workflow.ownerPublish','workflow.ownerAcceptRoute','workflow.ownerVersionDetail','workflow.ownerRouteTargets','workflow.ownerAllIncomingRoutes') THEN workflow_owner_serving_enabled WHEN p_operation IN ('workflow.admissionReadiness','workflow.admissionConfigure') THEN workflow_admission_configuration_enabled WHEN p_operation IN ('workflow.page','workflow.downloadTarget') THEN workflow_attachment_reads_enabled WHEN p_operation IN ('workflow.detach','workflow.retireClosed','workflow.closedReservationPage','workflow.retireUnspent') THEN workflow_attachment_retirement_enabled WHEN p_operation IN ('workflow.cancel','workflow.reservationPage') THEN workflow_attachment_cancellation_enabled WHEN p_operation IN ('workflow.recoveryApprove','workflow.recoveryOpen','workflow.recoveryObserve','workflow.recoveryJobs','workflow.recoveryCandidates','workflow.recoveryRenew','workflow.recoveryRecheckApprove','workflow.recoveryRecheckOpen','workflow.recoveryRecheckObserve') THEN workflow_attachment_recovery_enabled WHEN p_operation IN ('workflow.removalApprove','workflow.removalTarget','workflow.removalSpend','workflow.removalTerminal','workflow.removalRenew','workflow.removalEvidence','workflow.removalSettle') THEN workflow_attachment_recovery_enabled AND workflow_attachment_removal_enabled WHEN p_operation IN ('workflow.multipartDiscover','workflow.multipartClaim','workflow.multipartWork','workflow.multipartSpend','workflow.multipartObserve','workflow.multipartStoredTarget','workflow.multipartPublish') THEN workflow_attachment_multipart_enabled AND workflow_attachment_transfers_enabled WHEN p_operation='workflow.reserve' THEN workflow_attachment_reservations_enabled AND workflow_attachment_ownership_enabled AND workflow_attachment_transfers_enabled ELSE workflow_attachment_transfers_enabled END)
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
  WHEN 'workflow.recoveryCandidates' THEN 'p_request'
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
  WHEN 'workflow.recoveryCandidates' THEN result:=tw_identity.workflow_recovery_candidates_v1(v->'p_request');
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
