-- Review-only writer inventory. No issuer, grant, provider call or write
-- to application data. An ordinary observation is NOT independent drain proof.
-- Apply only after the inactive contract reconciliation candidate.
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
 OR to_regprocedure('tw_identity.workflow_exact_keys(jsonb,text[])') IS NULL
 OR to_regprocedure('tw_identity.workflow_removal_settle_evidence_v1(jsonb)') IS NULL
 OR to_regprocedure('tw_identity.workflow_recovery_freeze_guard_v1()') IS NULL
 OR to_regclass('tw_identity.workflow_multipart_dispatch_v1') IS NULL
 THEN RAISE EXCEPTION 'Inactive writer inventory prerequisites required';END IF;
END $guard$;

CREATE FUNCTION tw_identity.workflow_writer_drain_inventory_v1(p_job uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $inventory$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;
 a tw_identity.workflow_attachment_attempts_v1%rowtype;
 r tw_identity.workflow_attachment_reservations%rowtype;
 operations jsonb; n integer; latest jsonb;
BEGIN
 -- This is deliberately inaccessible to application users and services.
 -- Review only; a future independent authority requires a separate ACL review.
 IF current_user<>'postgres' OR session_user<>'postgres' OR p_job IS NULL
 OR current_setting('transaction_isolation')<>'read committed'
 OR current_setting('session_replication_role')<>'origin'
 THEN RAISE EXCEPTION 'Writer inventory unavailable' USING errcode='42501';END IF;
 -- Serialize with canonical dispatch spend and recovery freeze admission.
 PERFORM tw_identity.storage_lock_budget_v2();
 IF EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g WHERE singleton
  AND NOT workflow_owner_serving_enabled AND NOT workflow_attachment_recovery_enabled AND NOT workflow_attachment_removal_enabled
  AND NOT EXISTS(SELECT 1 FROM jsonb_each(to_jsonb(g)) e WHERE e.key ~ '^workflow_.*_enabled$' AND e.value IS DISTINCT FROM 'false'::jsonb))
 THEN RAISE EXCEPTION 'Writer inventory unavailable' USING errcode='42501';END IF;
 -- Require the five canonical freeze hooks to be present and enabled.
 IF (SELECT count(*) FROM pg_catalog.pg_trigger t WHERE NOT t.tgisinternal
  AND t.tgname='workflow_recovery_freeze_v1'
  AND t.tgfoid='tw_identity.workflow_recovery_freeze_guard_v1()'::regprocedure
  AND t.tgenabled IN ('O','A') AND t.tgrelid IN (
   'tw_identity.workflow_attachment_dispatch_v1'::regclass,
   'tw_identity.workflow_attachment_observations_v1'::regclass,
   'tw_identity.workflow_multipart_dispatch_v1'::regclass,
   'tw_identity.workflow_multipart_observations_v1'::regclass,
   'tw_identity.workflow_attachment_publications_v1'::regclass))<>5
 THEN RAISE EXCEPTION 'Writer inventory freeze hooks unavailable';END IF;
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=p_job;
 SELECT * INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1
 WHERE attempt_id=j.attempt_id AND org_id=j.org_id AND destination_id=j.destination_id;
 SELECT * INTO STRICT r FROM tw_identity.workflow_attachment_reservations
 WHERE id=a.reservation_id AND org_id=a.org_id AND object_id=a.object_id AND destination_id=a.destination_id AND field_id=a.field_id;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_object_identity_v2 i
  WHERE (i.object_id,i.reservation_kind,i.reservation_id,i.destination_id,i.slot_id)=(a.object_id,'workflow',a.reservation_id,a.destination_id,a.field_id))
 OR NOT coalesce(tw_identity.runtime_destination_registered(a.destination_id),false)
 OR NOT coalesce(tw_identity.physical_binding_matches(a.destination_id,r.binding_mode,r.binding_fingerprint),false)
 OR a.transfer_kind NOT IN ('single','multipart')
 THEN RAISE EXCEPTION 'Writer inventory identity changed';END IF;
 -- The recovery-operation view selects only the latest operation. Inventory
 -- must instead include every spend, with no filtering of uncertain writes.
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_dispatch_v1 WHERE attempt_id=a.attempt_id AND (a.transfer_kind<>'single' OR org_id<>a.org_id))
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_dispatch_v1 WHERE attempt_id=a.attempt_id AND (a.transfer_kind<>'multipart' OR org_id<>a.org_id OR destination_id<>a.destination_id))
 THEN RAISE EXCEPTION 'Writer inventory ledger mismatch';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('operationId',d.operation_id,'intentDigest',d.intent_digest,'sequence',d.seq,'action',d.action,'ledgerAcknowledged',d.ack) ORDER BY d.seq),'[]'::jsonb)
 INTO operations
 FROM (
  SELECT s.operation_id,s.intent_digest,1 AS seq,'put'::text AS action,
   EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_observations_v1 o
    WHERE (o.operation_id,o.attempt_id,o.org_id,o.intent_digest,o.destination_id)=(s.operation_id,s.attempt_id,s.org_id,s.intent_digest,a.destination_id)) AS ack
  FROM tw_identity.workflow_attachment_dispatch_v1 s WHERE s.attempt_id=a.attempt_id
  UNION ALL
  SELECT m.operation_id,m.intent_digest,m.sequence,m.action,
   EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_observations_v1 o
    WHERE (o.operation_id,o.attempt_id,o.org_id,o.destination_id,o.sequence,o.intent_digest)=(m.operation_id,m.attempt_id,m.org_id,m.destination_id,m.sequence,m.intent_digest)) AS ack
  FROM tw_identity.workflow_multipart_dispatch_v1 m WHERE m.attempt_id=a.attempt_id
 ) d;
 n:=jsonb_array_length(operations);
 IF n<1 OR n>4 OR (a.transfer_kind='single' AND n<>1)
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(operations) WITH ORDINALITY AS x(item,ordinal)
  WHERE (x.item->>'sequence')::integer<>x.ordinal
  OR x.item->>'action' IS DISTINCT FROM CASE WHEN a.transfer_kind='single' THEN 'put' WHEN x.ordinal=1 THEN 'start' WHEN x.ordinal IN (2,3) THEN 'part' ELSE 'finish' END)
 OR (SELECT count(DISTINCT x.item->>'operationId') FROM jsonb_array_elements(operations) AS x(item))<>n
 THEN RAISE EXCEPTION 'Writer inventory geometry mismatch';END IF;
 latest:=operations->(n-1);
 IF (latest->>'operationId',latest->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 THEN RAISE EXCEPTION 'Writer inventory recovery operation changed';END IF;
 -- Deliberately no claim of physical drain, writer exclusion or cleanup
 -- eligibility, even if every existing ledger observation is present.
 RETURN jsonb_build_object('jobId',j.job_id,'attemptId',a.attempt_id,'organizationId',a.org_id,
  'reservationId',a.reservation_id,'objectId',a.object_id,'destinationId',a.destination_id,
  'bindingMode',r.binding_mode,'bindingFingerprint',r.binding_fingerprint,'transferKind',a.transfer_kind,
  'operations',operations,'physicalDrain','unverified','externalWriters','unverified');
END $inventory$;
REVOKE ALL ON FUNCTION tw_identity.workflow_writer_drain_inventory_v1(uuid)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
COMMIT;
