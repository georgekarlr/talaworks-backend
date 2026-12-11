-- Closed source candidate. No grants, migration execution or activation.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_transfer_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_reads_review_only_v1' AND convalidated)
 OR to_regprocedure('public.tw_user_workflow_storage_v1(text,text,text)') IS NULL
 THEN RAISE EXCEPTION 'Inactive D3 endpoint prerequisites required';END IF;
END $guard$;
CREATE FUNCTION tw_identity.workflow_signed_reserve_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE s jsonb;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR tw_identity.actor() IS DISTINCT FROM auth.uid()
 OR NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['scope','requestKey','bytes','mime','sha256']),false)
 THEN RAISE EXCEPTION 'Workflow reservation denied' USING errcode='42501';END IF;
 s:=q->'scope';
 IF NOT coalesce(tw_identity.workflow_exact_keys(s,ARRAY['organizationId','groupId','applicationId','visitId','stepInstanceId','submissionId','fieldId','visitRevision','stepRevision','submissionRevision']),false)
 OR NOT coalesce(tw_identity.workflow_integer(q->'bytes',1,5000000),false)
 OR NOT coalesce(tw_identity.workflow_integer(s->'visitRevision',1,2147483644),false)
 OR NOT coalesce(tw_identity.workflow_integer(s->'stepRevision',1,2147483646),false)
 OR NOT coalesce(tw_identity.workflow_integer(s->'submissionRevision',1,2147483644),false)
 THEN RAISE EXCEPTION 'Workflow reservation invalid' USING errcode='22023';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 RETURN tw_identity.workflow_reserve_attachment((s->>'organizationId')::uuid,(s->>'groupId')::uuid,(s->>'applicationId')::uuid,(s->>'visitId')::uuid,
 (s->>'stepInstanceId')::uuid,(s->>'submissionId')::uuid,(s->>'visitRevision')::integer,(s->>'stepRevision')::integer,(s->>'submissionRevision')::integer,
 (s->>'fieldId')::uuid,(q->>'requestKey')::uuid,(q->>'bytes')::bigint,q->>'mime',q->>'sha256');
END $f$;
CREATE FUNCTION tw_identity.workflow_signed_read_v1(q jsonb,p_after uuid,p_limit integer,p_attachment uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR tw_identity.actor() IS DISTINCT FROM auth.uid()
 OR NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['organizationId','groupId','applicationId','visitId','stepInstanceId','submissionId','fieldId','submissionRevision','access','history']),false)
 OR jsonb_typeof(q->'history') IS DISTINCT FROM 'boolean'
 OR NOT coalesce(tw_identity.workflow_integer(q->'submissionRevision',1,2147483646),false)
 THEN RAISE EXCEPTION 'Workflow read denied' USING errcode='42501';END IF;
 IF p_attachment IS NULL THEN
  RETURN tw_identity.workflow_attachment_page_v1((q->>'organizationId')::uuid,(q->>'groupId')::uuid,(q->>'applicationId')::uuid,(q->>'visitId')::uuid,
   (q->>'stepInstanceId')::uuid,(q->>'submissionId')::uuid,(q->>'fieldId')::uuid,q->>'access',(q->>'history')::boolean,(q->>'submissionRevision')::integer,p_after,p_limit);
 END IF;
 IF p_after IS NOT NULL OR p_limit IS NOT NULL THEN RAISE EXCEPTION 'Workflow target denied';END IF;
 RETURN tw_identity.workflow_attachment_download_target_v1((q->>'organizationId')::uuid,(q->>'groupId')::uuid,(q->>'applicationId')::uuid,(q->>'visitId')::uuid,
  (q->>'stepInstanceId')::uuid,(q->>'submissionId')::uuid,(q->>'fieldId')::uuid,q->>'access',(q->>'history')::boolean,(q->>'submissionRevision')::integer,p_attachment);
END $f$;
CREATE FUNCTION tw_identity.workflow_signed_receipt_lookup_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE d jsonb;a uuid;
BEGIN
 -- Resolver independently validates scope, current access and original session.
 d:=tw_identity.workflow_private_resolve_destination_v1(q);
 SELECT attempt_id INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1 WHERE reservation_id=(q->>'reservationId')::uuid AND actor_id=auth.uid() AND session_id::text=auth.jwt()->>'session_id';
 RETURN tw_identity.workflow_private_publication_receipt_v1(q,(d->>'destinationId')::uuid,d->>'mode',d->>'fingerprint',a);
END $f$;
REVOKE ALL ON FUNCTION tw_identity.workflow_signed_reserve_v1(jsonb),tw_identity.workflow_signed_read_v1(jsonb,uuid,integer,uuid),tw_identity.workflow_signed_receipt_lookup_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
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
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['workflow.claim','workflow.spend','workflow.observe','workflow.storedTarget','workflow.publish','workflow.receipt','workflow.resolveDestination','workflow.reserve','workflow.page','workflow.downloadTarget','workflow.receiptLookup'])
 OR p_envelope IS NULL OR octet_length(p_envelope) NOT BETWEEN 1 AND 16384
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
 IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND CASE WHEN p_operation IN ('workflow.page','workflow.downloadTarget') THEN workflow_attachment_reads_enabled WHEN p_operation='workflow.reserve' THEN workflow_attachment_reservations_enabled AND workflow_attachment_ownership_enabled AND workflow_attachment_transfers_enabled ELSE workflow_attachment_transfers_enabled END)
 THEN RAISE EXCEPTION 'Workflow storage unavailable' USING errcode='42501';END IF;
 prior_context:=current_setting('tw.user_storage_context',true);
 e:=tw_attachment_http_private.begin_workflow_storage_call_v1(p_operation,p_envelope,p_signature);
 v:=e->'payload';
 expected:=CASE p_operation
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
 OR EXISTS(SELECT 1 FROM jsonb_each(v) j WHERE CASE WHEN j.key='p_request' THEN jsonb_typeof(j.value)<>'object' WHEN j.key IN ('p_bytes','p_limit') THEN jsonb_typeof(j.value)<>'number' WHEN j.key='p_after' THEN jsonb_typeof(j.value) NOT IN ('string','null') ELSE jsonb_typeof(j.value)<>'string' END)
 THEN RAISE EXCEPTION 'Invalid workflow proof payload' USING errcode='42501';END IF;
 CASE p_operation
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
