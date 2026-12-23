-- Disposable cluster only. Catalog/accounting assertions and rejected inserts.
-- No flags, grants, constraints or existing data are changed.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
SET LOCAL timezone='UTC';
SET LOCAL datestyle='ISO, YMD';
DO $review$
DECLARE t record; f record; r record; rel oid; proc oid; owner_id oid;
 fixture constant uuid:='12345678-1234-4234-8234-000000000001';
 meter_row tw_identity.workflow_writer_completion_evidence_v1%rowtype;
 measured bigint;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR current_setting('listen_addresses')<>''
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g WHERE singleton
  AND NOT workflow_owner_serving_enabled AND NOT workflow_attachment_recovery_enabled AND NOT workflow_attachment_removal_enabled
  AND NOT EXISTS(SELECT 1 FROM jsonb_each(to_jsonb(g)) e WHERE e.key ~ '^workflow_.*_enabled$' AND e.value IS DISTINCT FROM 'false'::jsonb))
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 THEN RAISE EXCEPTION 'Inactive isolated database required';END IF;
 SELECT oid INTO STRICT owner_id FROM pg_catalog.pg_roles WHERE rolname='postgres';
 FOR t IN SELECT * FROM (VALUES
  ('workflow_writer_completion_evidence_v1','workflow_writer_completion_review_only_v1',true),
  ('database_workflow_writer_completion_v1','workflow_writer_reserve_review_only_v1',false),
  ('workflow_writer_collector_checkpoints_v1','workflow_writer_collector_checkpoint_review_only_v1',true)
 ) v(relname,guard_name,metered) LOOP
  rel:=to_regclass('tw_identity.'||t.relname);
  IF rel IS NULL OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_class c WHERE c.oid=rel AND c.relrowsecurity AND c.relowner=owner_id)
   OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_constraint c WHERE c.conrelid=rel AND c.conname=t.guard_name AND c.contype='c' AND c.convalidated AND pg_catalog.pg_get_expr(c.conbin,c.conrelid)='false')
   OR EXISTS(SELECT 1 FROM pg_catalog.pg_class c CROSS JOIN LATERAL aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a WHERE c.oid=rel AND a.grantee=0)
   OR EXISTS(SELECT 1 FROM pg_catalog.pg_attribute c CROSS JOIN LATERAL aclexplode(c.attacl) a WHERE c.attrelid=rel AND a.grantee=0)
   OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_trigger g WHERE g.tgrelid=rel AND NOT g.tgisinternal AND g.tgenabled IN ('O','A') AND g.tgtype=34 AND g.tgfoid=to_regprocedure('tw_identity.deny_unmetered_database_truncate_v1()'))
  THEN RAISE EXCEPTION 'Closed table catalog mismatch: %',t.relname;END IF;
  IF t.metered AND (
   NOT EXISTS(SELECT 1 FROM pg_catalog.pg_trigger g WHERE g.tgrelid=rel AND NOT g.tgisinternal AND g.tgenabled IN ('O','A') AND g.tgtype=27 AND g.tgfoid=to_regprocedure('tw_identity.storage_deny_history_change_v2()'))
   OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_trigger g WHERE g.tgrelid=rel AND NOT g.tgisinternal AND g.tgenabled IN ('O','A') AND g.tgtype=29 AND g.tgfoid=to_regprocedure('tw_identity.account_database_quota_v1()')))
  THEN RAISE EXCEPTION 'Immutable meter trigger mismatch: %',t.relname;END IF;
  FOR r IN SELECT oid,rolname FROM pg_catalog.pg_roles WHERE rolname IN
   ('anon','authenticated','service_role','authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner','tw_attachment_service','tw_attachment_cleanup','tw_storage_v2_registry_owner','tw_attachment_api_login','tw_attachment_cleanup_login') LOOP
   IF has_table_privilege(r.oid,rel,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege(r.oid,rel,'SELECT,INSERT,UPDATE,REFERENCES')
   THEN RAISE EXCEPTION 'Unexpected table access: % / %',t.relname,r.rolname;END IF;
  END LOOP;
 END LOOP;
 FOR f IN SELECT * FROM (VALUES
  ('workflow_writer_drain_inventory_v1(uuid)'),('workflow_writer_completion_admissions_v1(uuid)'),
  ('workflow_writer_completion_quote_v1(uuid,jsonb)'),('workflow_writer_completion_reserve_snapshot_v1(uuid)')
 ) v(signature) LOOP
  proc:=to_regprocedure('tw_identity.'||f.signature);
  IF proc IS NULL OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=proc AND p.proowner=owner_id AND NOT p.prosecdef)
   OR EXISTS(SELECT 1 FROM pg_catalog.pg_proc p CROSS JOIN LATERAL aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a WHERE p.oid=proc AND a.grantee=0)
  THEN RAISE EXCEPTION 'Private function catalog mismatch: %',f.signature;END IF;
  FOR r IN SELECT oid,rolname FROM pg_catalog.pg_roles WHERE rolname IN
   ('anon','authenticated','service_role','authenticator','supabase_auth_admin','tw_attachment_http_transfer','tw_attachment_http_cleanup','tw_attachment_http_owner','tw_attachment_http_cleanup_owner','tw_attachment_http_guard_owner','tw_attachment_http_hook_owner','tw_attachment_service','tw_attachment_cleanup','tw_storage_v2_registry_owner','tw_attachment_api_login','tw_attachment_cleanup_login') LOOP
   IF has_function_privilege(r.oid,proc,'EXECUTE') THEN RAISE EXCEPTION 'Unexpected function access: % / %',f.signature,r.rolname;END IF;
  END LOOP;
 END LOOP;
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_writer_completion_evidence_v1)
 OR EXISTS(SELECT 1 FROM tw_identity.database_workflow_writer_completion_v1)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_writer_collector_checkpoints_v1)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 q WHERE q.reserved_bytes IS DISTINCT FROM
  (coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_attempt_completion_v1 h WHERE h.org_id=q.org_id),0)
   +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_case_completion_v1 h WHERE h.org_id=q.org_id),0)
   +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_visit_completion_v1 h WHERE h.org_id=q.org_id),0)
   +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_unit_completion_v1 h WHERE h.org_id=q.org_id),0)
   +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_transfer_completion_v1 h WHERE h.org_id=q.org_id),0)
   +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_writer_completion_v1 h WHERE h.org_id=q.org_id),0)))
 THEN RAISE EXCEPTION 'Closed writer accounting mismatch';END IF;
 IF tw_identity.database_quota_scope_v1('workflow_writer_completion_evidence_v1',jsonb_build_object('org_id',fixture)) IS DISTINCT FROM fixture
 OR tw_identity.database_quota_scope_v1('workflow_writer_collector_checkpoints_v1',jsonb_build_object('org_id',fixture)) IS DISTINCT FROM fixture
 THEN RAISE EXCEPTION 'Canonical scope mapping mismatch';END IF;
 -- Stress JSON escaping in a typed row without accepting evidence. This is
 -- deliberately synthetic, not a valid signed receipt or maximum-size proof.
 meter_row.operation_id:=fixture;meter_row.job_id:=fixture;meter_row.attempt_id:=fixture;
 meter_row.org_id:=fixture;meter_row.destination_id:=fixture;meter_row.sequence:=4;
 meter_row.intent_digest:=repeat('a',64);meter_row.collector_id:=fixture;
 meter_row.receipt_digest:=repeat('b',64);meter_row.payload:=repeat(chr(1),2048);
 meter_row.signature:=repeat('A',86);meter_row.stored_at:='2026-01-01T00:00:00.123456+00:00'::timestamptz;
 measured:=tw_identity.database_quota_row_bytes_v1(to_jsonb(meter_row));
 IF measured IS NULL OR measured<>octet_length(convert_to(to_jsonb(meter_row)::text,'UTF8')) OR measured>16384
 THEN RAISE EXCEPTION 'Synthetic evidence row-byte ceiling failed';END IF;
 RAISE NOTICE 'Synthetic escaped evidence row charge: % bytes (not a proven maximum)',measured;
END $review$;

-- Attempt well-shaped rows. Require each specific closed constraint, not
-- an unrelated missing parent/NOT NULL failure. All work rolls back.
DO $negative$
DECLARE fixture constant uuid:='12345678-1234-4234-8234-000000000001'; blocked text;
BEGIN
 BEGIN
  INSERT INTO tw_identity.workflow_writer_completion_evidence_v1(operation_id,job_id,attempt_id,org_id,destination_id,sequence,intent_digest,collector_id,receipt_digest,payload,signature)
  VALUES(fixture,fixture,fixture,fixture,fixture,1,repeat('a',64),fixture,repeat('b',64),'{}',repeat('A',86));
  RAISE EXCEPTION 'Evidence insert unexpectedly accepted';
 EXCEPTION WHEN check_violation THEN
  GET STACKED DIAGNOSTICS blocked=CONSTRAINT_NAME;
  IF blocked IS DISTINCT FROM 'workflow_writer_completion_review_only_v1' THEN RAISE;END IF;
 END;
 BEGIN
  INSERT INTO tw_identity.database_workflow_writer_completion_v1(attempt_id,org_id,destination_id,transfer_kind,initial_bytes,remaining_bytes)
  VALUES(fixture,fixture,fixture,'single',16384,16384);
  RAISE EXCEPTION 'Reserve insert unexpectedly accepted';
 EXCEPTION WHEN check_violation THEN
  GET STACKED DIAGNOSTICS blocked=CONSTRAINT_NAME;
  IF blocked IS DISTINCT FROM 'workflow_writer_reserve_review_only_v1' THEN RAISE;END IF;
 END;
 BEGIN
  INSERT INTO tw_identity.workflow_writer_collector_checkpoints_v1(org_id,destination_id,binding_mode,binding_fingerprint,revision,registry_digest,previous_digest,accepted_at_ms,root_id,canonical_snapshot,payload,signature)
  VALUES(fixture,fixture,'talaworks_managed',repeat('a',64),1,encode(sha256(convert_to('talaworks-writer-collector-registry-v1'||chr(10)||'{}','UTF8')),'hex'),NULL,1767225600000,fixture,'{}','{}',repeat('A',86));
  RAISE EXCEPTION 'Checkpoint insert unexpectedly accepted';
 EXCEPTION WHEN check_violation THEN
  GET STACKED DIAGNOSTICS blocked=CONSTRAINT_NAME;
  IF blocked IS DISTINCT FROM 'workflow_writer_collector_checkpoint_review_only_v1' THEN RAISE;END IF;
 END;
END $negative$;
ROLLBACK;
