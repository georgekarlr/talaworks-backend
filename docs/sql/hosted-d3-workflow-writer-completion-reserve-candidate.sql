-- Inactive dedicated writer-evidence reserve review. No allocation,
-- consumption, release, backfill, or enabled insertion in this candidate.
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
 OR to_regprocedure('tw_identity.workflow_writer_completion_quote_v1(uuid,jsonb)') IS NULL
 OR to_regclass('tw_identity.database_attempt_completion_v1') IS NULL
 OR to_regclass('tw_identity.database_case_completion_v1') IS NULL
 OR to_regclass('tw_identity.database_workflow_visit_completion_v1') IS NULL
 OR to_regclass('tw_identity.database_workflow_unit_completion_v1') IS NULL
 OR to_regclass('tw_identity.database_workflow_transfer_completion_v1') IS NULL
 THEN RAISE EXCEPTION 'Inactive writer reserve prerequisites required';END IF;
END $guard$;

-- Like existing completion holds, this is proposed quota bookkeeping, not
-- an evidence row or provider storage charge. Geometry is provisional:
-- a 16 KiB ceiling per evidence envelope row, not a measured allocation.
CREATE TABLE tw_identity.database_workflow_writer_completion_v1(
 attempt_id uuid PRIMARY KEY,
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 destination_id uuid NOT NULL,
 transfer_kind text NOT NULL CHECK(transfer_kind IN ('single','multipart')),
 initial_bytes bigint NOT NULL CHECK(
  (transfer_kind='single' AND initial_bytes=16384)
  OR (transfer_kind='multipart' AND initial_bytes=65536)),
 remaining_bytes bigint NOT NULL CHECK(remaining_bytes BETWEEN 0 AND initial_bytes),
 FOREIGN KEY(attempt_id,org_id,destination_id,transfer_kind)
  REFERENCES tw_identity.workflow_attachment_attempts_v1(attempt_id,org_id,destination_id,transfer_kind),
 CONSTRAINT workflow_writer_reserve_review_only_v1 CHECK(false)
);
ALTER TABLE tw_identity.database_workflow_writer_completion_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.database_workflow_writer_completion_v1
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER writer_reserve_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.database_workflow_writer_completion_v1
 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();

-- Read-only post-freeze snapshot; no pre-admission allocation entry.
-- Byte fields are decimal strings for the private bigint parser.
CREATE FUNCTION tw_identity.workflow_writer_completion_reserve_snapshot_v1(p_job uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' SET timezone='UTC' SET datestyle='ISO, YMD' AS $snapshot$
DECLARE inventory jsonb;
 quota tw_identity.organization_database_quota_v1%rowtype;
 v_hold tw_identity.database_workflow_writer_completion_v1%rowtype;
 v_attempt uuid;v_org uuid;v_kind text;
 v_legacy numeric;v_other numeric;v_rows bigint;v_stored numeric;v_has_hold boolean;
BEGIN
 inventory:=tw_identity.workflow_writer_drain_inventory_v1(p_job);
 IF (SELECT count(*) FROM pg_catalog.pg_constraint c
  WHERE c.contype='c' AND c.convalidated AND pg_catalog.pg_get_expr(c.conbin,c.conrelid)='false'
  AND ((c.conrelid='tw_identity.workflow_writer_completion_evidence_v1'::regclass AND c.conname='workflow_writer_completion_review_only_v1')
   OR (c.conrelid='tw_identity.database_workflow_writer_completion_v1'::regclass AND c.conname='workflow_writer_reserve_review_only_v1')))<>2
 THEN RAISE EXCEPTION 'Closed writer review schema required';END IF;
 v_attempt:=(inventory->>'attemptId')::uuid;v_org:=(inventory->>'organizationId')::uuid;v_kind:=inventory->>'transferKind';
 -- The inventory takes the existing canonical budget lock first. Hold the
 -- organization quota row stable while reading committed per-org balances.
 SELECT q.* INTO STRICT quota FROM tw_identity.organization_database_quota_v1 q
 WHERE q.org_id=v_org FOR SHARE OF q;
 IF quota.enforcement_enabled THEN RAISE EXCEPTION 'Writer reserve review unavailable';END IF;
 SELECT h.* INTO v_hold FROM tw_identity.database_workflow_writer_completion_v1 h WHERE h.attempt_id=v_attempt;
 v_has_hold:=FOUND;
 IF v_has_hold AND (v_hold.org_id,v_hold.destination_id::text,v_hold.transfer_kind)
  IS DISTINCT FROM (v_org,inventory->>'destinationId',v_kind)
 THEN RAISE EXCEPTION 'Writer reserve scope mismatch';END IF;
 SELECT
  coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_attempt_completion_v1 h WHERE h.org_id=v_org),0)
  +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_case_completion_v1 h WHERE h.org_id=v_org),0)
  +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_visit_completion_v1 h WHERE h.org_id=v_org),0)
  +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_unit_completion_v1 h WHERE h.org_id=v_org),0)
  +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_transfer_completion_v1 h WHERE h.org_id=v_org),0)
 INTO v_legacy;
 SELECT coalesce(sum(h.remaining_bytes),0) INTO v_other
 FROM tw_identity.database_workflow_writer_completion_v1 h WHERE h.org_id=v_org AND h.attempt_id<>v_attempt;
 SELECT count(*),coalesce(sum(tw_identity.database_quota_row_bytes_v1(to_jsonb(e))),0)
 INTO v_rows,v_stored FROM tw_identity.workflow_writer_completion_evidence_v1 e
 WHERE e.attempt_id=v_attempt;
 IF quota.reserved_bytes IS DISTINCT FROM v_legacy+v_other+coalesce(v_hold.remaining_bytes,0)
 OR v_has_hold OR v_rows<>0 OR v_stored<>0 OR v_other<>0
 THEN RAISE EXCEPTION 'Closed writer reserve aggregate mismatch';END IF;
 -- The closed constraints admit no hold or evidence rows. Fail closed on
 -- any such data instead of implying this review can allocate or consume.
 RETURN jsonb_build_object('attemptId',v_attempt,'organizationId',v_org,'transferKind',v_kind,
  'usedBytes',quota.used_bytes::text,'reservedBytes',quota.reserved_bytes::text,
  'limitBytes',quota.limit_bytes::text,'legacyReservedBytes',v_legacy::text,
  'otherEvidenceReservedBytes',v_other::text,'hold',NULL::jsonb,
  'storedRows',v_rows,'storedBytes',v_stored::text);
END $snapshot$;
REVOKE ALL ON FUNCTION tw_identity.workflow_writer_completion_reserve_snapshot_v1(uuid)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;

-- Reconcile existing totals without altering balances. The new empty
-- reserve table contributes zero; a mismatch aborts installation.
DO $totals$ BEGIN
 IF EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 q WHERE q.reserved_bytes IS DISTINCT FROM
  (coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_attempt_completion_v1 h WHERE h.org_id=q.org_id),0)
   +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_case_completion_v1 h WHERE h.org_id=q.org_id),0)
   +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_visit_completion_v1 h WHERE h.org_id=q.org_id),0)
   +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_unit_completion_v1 h WHERE h.org_id=q.org_id),0)
   +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_transfer_completion_v1 h WHERE h.org_id=q.org_id),0)
   +coalesce((SELECT sum(h.remaining_bytes) FROM tw_identity.database_workflow_writer_completion_v1 h WHERE h.org_id=q.org_id),0)))
 THEN RAISE EXCEPTION 'Writer reserve aggregate mismatch';END IF;
END $totals$;
COMMIT;
