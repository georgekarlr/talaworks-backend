-- Private read-only byte quotation, not verified ingestion or a quota grant.
-- Apply only after the closed completion evidence schema in isolated review.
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
 OR to_regprocedure('tw_identity.workflow_writer_completion_admissions_v1(uuid)') IS NULL
 OR to_regprocedure('tw_identity.database_quota_row_bytes_v1(jsonb)') IS NULL
 OR to_regclass('tw_identity.workflow_writer_completion_evidence_v1') IS NULL
 THEN RAISE EXCEPTION 'Inactive completion quote prerequisites required';END IF;
END $guard$;

CREATE FUNCTION tw_identity.workflow_writer_completion_quote_v1(p_job uuid,p_candidates jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' SET timezone='UTC' SET datestyle='ISO, YMD' AS $quote$
DECLARE inventory jsonb;item jsonb;op jsonb;
 proposed tw_identity.workflow_writer_completion_evidence_v1%rowtype;
 v_stored_at timestamptz;v_previous integer:=0;v_bytes bigint;items jsonb:='[]'::jsonb;
BEGIN
 -- Reuse the existing postgres-only, all-off, canonical-lock inventory.
 inventory:=tw_identity.workflow_writer_drain_inventory_v1(p_job);
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_constraint c
  WHERE c.conrelid='tw_identity.workflow_writer_completion_evidence_v1'::regclass
  AND c.conname='workflow_writer_completion_review_only_v1' AND c.contype='c'
  AND c.convalidated AND pg_catalog.pg_get_expr(c.conbin,c.conrelid)='false')
 THEN RAISE EXCEPTION 'Closed completion evidence schema required';END IF;
 IF jsonb_typeof(p_candidates) IS DISTINCT FROM 'array'
 THEN RAISE EXCEPTION 'Invalid completion quote batch';END IF;
 IF jsonb_array_length(p_candidates)>jsonb_array_length(inventory->'operations')
 OR tw_identity.database_quota_row_bytes_v1(p_candidates)>32768
 THEN RAISE EXCEPTION 'Invalid completion quote batch';END IF;
 v_stored_at:=clock_timestamp();
 FOR item IN SELECT value FROM jsonb_array_elements(p_candidates) LOOP
  IF NOT coalesce(tw_identity.workflow_exact_keys(item,ARRAY['attempt_id','collector_id','destination_id','intent_digest','job_id','operation_id','org_id','payload','receipt_digest','sequence','signature']),false)
  THEN RAISE EXCEPTION 'Invalid completion quote row';END IF;
  proposed:=jsonb_populate_record(NULL::tw_identity.workflow_writer_completion_evidence_v1,item);
  IF (to_jsonb(proposed)-'stored_at') IS DISTINCT FROM item
  OR proposed.job_id IS DISTINCT FROM p_job
  OR proposed.attempt_id::text IS DISTINCT FROM inventory->>'attemptId'
  OR proposed.org_id::text IS DISTINCT FROM inventory->>'organizationId'
  OR proposed.destination_id::text IS DISTINCT FROM inventory->>'destinationId'
  OR proposed.collector_id IS NULL OR proposed.operation_id IS NULL
  OR proposed.sequence IS NULL OR proposed.sequence<=v_previous
  OR proposed.sequence>jsonb_array_length(inventory->'operations')
  OR NOT coalesce(proposed.intent_digest~'^[a-f0-9]{64}$',false)
  OR NOT coalesce(proposed.receipt_digest~'^[a-f0-9]{64}$',false)
  OR NOT coalesce(octet_length(convert_to(proposed.payload,'UTF8')) BETWEEN 1 AND 2048,false)
  OR NOT coalesce(proposed.signature~'^[A-Za-z0-9_-]{86}$',false)
  THEN RAISE EXCEPTION 'Invalid completion quote scope';END IF;
  op:=inventory->'operations'->(proposed.sequence-1);
  IF (proposed.operation_id::text,proposed.intent_digest) IS DISTINCT FROM (op->>'operationId',op->>'intentDigest')
  OR proposed.receipt_digest IS DISTINCT FROM encode(sha256(convert_to('talaworks-workflow-writer-completion-v1'||chr(10)||proposed.payload||chr(10)||proposed.signature,'UTF8')),'hex')
  OR EXISTS(SELECT 1 FROM tw_identity.workflow_writer_completion_evidence_v1 e
   WHERE e.operation_id=proposed.operation_id OR e.receipt_digest=proposed.receipt_digest
    OR (e.attempt_id,e.sequence)=(proposed.attempt_id,proposed.sequence))
  THEN RAISE EXCEPTION 'Completion quote identity changed';END IF;
  -- The digest check only binds the quoted bytes. It does not validate the
  -- collector signature or prove the provider outcome. Do not persist.
  proposed.stored_at:=v_stored_at;
  v_bytes:=tw_identity.database_quota_row_bytes_v1(to_jsonb(proposed));
  IF v_bytes IS NULL OR v_bytes<1 THEN RAISE EXCEPTION 'Completion quote unavailable';END IF;
  items:=items||jsonb_build_array(jsonb_build_object('operationId',proposed.operation_id,'receiptDigest',proposed.receipt_digest,'rowBytes',v_bytes));
  v_previous:=proposed.sequence;
 END LOOP;
 RETURN jsonb_build_object('jobId',p_job,'attemptId',inventory->>'attemptId','organizationId',inventory->>'organizationId','storedAt',v_stored_at,'items',items);
END $quote$;
REVOKE ALL ON FUNCTION tw_identity.workflow_writer_completion_quote_v1(uuid,jsonb)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
COMMIT;
