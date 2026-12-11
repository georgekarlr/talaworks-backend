-- Source candidate only. Requires the inactive D3 completion reserve candidate.
-- No migration execution, new grants, entitlement or provider action.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL timezone='UTC';
SET LOCAL datestyle='ISO, YMD';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1,
 tw_identity.database_attempt_completion_v1,tw_identity.database_case_completion_v1,
 tw_identity.workflow_visits,tw_identity.workflow_submission_units,
 tw_identity.workflow_step_instances,tw_identity.workflow_optional_closures,
 tw_identity.workflow_chat_entries,tw_identity.workflow_transition_receipts,
 tw_identity.workflow_attachment_reservations,tw_identity.workflow_attachment_reservation_receipts
 IN SHARE ROW EXCLUSIVE MODE;
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR (SELECT array_agg(c.relname::text ORDER BY c.relname COLLATE "C") FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p')) IS DISTINCT FROM ARRAY['approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','challenge_config','challenges','committed_attachments','data_case_events','data_case_workflow','data_intake_gate','data_submissions','database_attempt_completion_v1','database_case_completion_v1','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','identities','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organization_database_quota_v1','organizations','principals','storage_attempt_budget_v2','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_retained_capacity_v2','workflow_admissions','workflow_applications','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits']
 OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p') AND (c.relowner<>'postgres'::regrole OR NOT c.relrowsecurity OR c.relforcerowsecurity OR c.relkind<>'r'))
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 q WHERE q.reserved_bytes IS DISTINCT FROM
  (coalesce((SELECT sum(a.remaining_bytes) FROM tw_identity.database_attempt_completion_v1 a WHERE a.org_id=q.org_id),0)
   +coalesce((SELECT sum(c.remaining_bytes) FROM tw_identity.database_case_completion_v1 c WHERE c.org_id=q.org_id),0)))
 THEN RAISE EXCEPTION 'Inactive compatible completion accounting required';END IF;
END $preflight$;

-- Provisional 32 KiB per active visit and per unfinished submission unit.
-- These are bookkeeping estimates, not measured upper bounds on future work.
CREATE TABLE tw_identity.database_workflow_visit_completion_v1(
 visit_id uuid PRIMARY KEY,
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 initial_bytes bigint NOT NULL CHECK(initial_bytes=32768),
 remaining_bytes bigint NOT NULL CHECK(remaining_bytes BETWEEN 0 AND initial_bytes),
 FOREIGN KEY(org_id,visit_id) REFERENCES tw_identity.workflow_visits(org_id,id)
);
CREATE TABLE tw_identity.database_workflow_unit_completion_v1(
 visit_id uuid NOT NULL,
 submission_id uuid NOT NULL,
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 initial_bytes bigint NOT NULL CHECK(initial_bytes=32768),
 remaining_bytes bigint NOT NULL CHECK(remaining_bytes BETWEEN 0 AND initial_bytes),
 PRIMARY KEY(visit_id,submission_id),
 FOREIGN KEY(visit_id,submission_id) REFERENCES tw_identity.workflow_submission_units(visit_id,id),
 FOREIGN KEY(org_id,visit_id) REFERENCES tw_identity.workflow_visits(org_id,id)
);
ALTER TABLE tw_identity.database_workflow_visit_completion_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE tw_identity.database_workflow_unit_completion_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.database_workflow_visit_completion_v1,tw_identity.database_workflow_unit_completion_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE TRIGGER workflow_visit_completion_no_truncate BEFORE TRUNCATE ON tw_identity.database_workflow_visit_completion_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER workflow_unit_completion_no_truncate BEFORE TRUNCATE ON tw_identity.database_workflow_unit_completion_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
INSERT INTO tw_identity.database_workflow_visit_completion_v1(visit_id,org_id,initial_bytes,remaining_bytes)
 SELECT id,org_id,32768,32768 FROM tw_identity.workflow_visits WHERE state='active';
INSERT INTO tw_identity.database_workflow_unit_completion_v1(visit_id,submission_id,org_id,initial_bytes,remaining_bytes)
 SELECT visit_id,id,org_id,32768,32768 FROM tw_identity.workflow_submission_units WHERE state IN ('awaiting_submission','draft','submitted');
WITH all_holds AS (
 SELECT org_id,remaining_bytes FROM tw_identity.database_workflow_visit_completion_v1
 UNION ALL SELECT org_id,remaining_bytes FROM tw_identity.database_workflow_unit_completion_v1
), totals AS (SELECT org_id,sum(remaining_bytes)::bigint AS bytes FROM all_holds GROUP BY org_id)
UPDATE tw_identity.organization_database_quota_v1 q SET reserved_bytes=q.reserved_bytes+t.bytes FROM totals t WHERE t.org_id=q.org_id;

-- Separate AFTER trigger: existing 48-table meter remains the sole actual
-- logical-byte writer. This trigger only changes reserved_bytes. Names sort
-- after zz_database_quota_v1, and all work is in the same transaction.
CREATE FUNCTION tw_identity.account_workflow_completion_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET timezone='UTC' SET datestyle='ISO, YMD' AS $workflow$
DECLARE before_row jsonb;after_row jsonb;org uuid;vid uuid;uid uuid;delta bigint;
 held bigint;allocated bigint:=0;consumed bigint:=0;released bigint:=0;
 unit_hold boolean:=false;visit_hold boolean:=false;terminal boolean:=false;unit_state text;visit_state text;
BEGIN
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('workflow_visits','workflow_submission_units','workflow_step_instances','workflow_optional_closures','workflow_chat_entries','workflow_transition_receipts')
 OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' OR TG_OP NOT IN ('INSERT','UPDATE') THEN RAISE EXCEPTION 'Invalid workflow completion trigger context' USING errcode='42501';END IF;
 IF TG_OP='UPDATE' THEN before_row:=to_jsonb(OLD);END IF;
 after_row:=to_jsonb(NEW);
 org:=tw_identity.database_quota_scope_v1(TG_TABLE_NAME,after_row);
 IF org IS NULL THEN RAISE EXCEPTION 'Workflow organization unavailable' USING errcode='23514';END IF;
 delta:=greatest(0,tw_identity.database_quota_row_bytes_v1(after_row)-coalesce(tw_identity.database_quota_row_bytes_v1(before_row),0));
 -- Serialize reserve changes with the existing organization's meter.
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Workflow quota unavailable' USING errcode='23514';END IF;
 IF TG_TABLE_NAME='workflow_visits' THEN
  vid:=(after_row->>'id')::uuid;
  IF TG_OP='INSERT' AND after_row->>'state'='active' THEN
   allocated:=32768;
   INSERT INTO tw_identity.database_workflow_visit_completion_v1 VALUES(vid,org,allocated,allocated);
  ELSIF TG_OP='UPDATE' AND before_row->>'state'='active' AND after_row->>'state' IN ('transferred','approved','rejected') THEN
   visit_hold:=true;
  END IF;
 ELSIF TG_TABLE_NAME='workflow_submission_units' THEN
  vid:=(after_row->>'visit_id')::uuid;uid:=(after_row->>'id')::uuid;
  IF TG_OP='INSERT' AND after_row->>'state' IN ('awaiting_submission','draft','submitted') THEN
   allocated:=32768;
   INSERT INTO tw_identity.database_workflow_unit_completion_v1 VALUES(vid,uid,org,allocated,allocated);
  ELSIF TG_OP='UPDATE' AND before_row->>'state' IS DISTINCT FROM after_row->>'state'
   AND after_row->>'state' IN ('submitted','accepted','cancelled') THEN
   unit_hold:=true;
   -- Optional cancellation requires the exact durable closure row.
   terminal:=after_row->>'state'='cancelled' AND EXISTS(
    SELECT 1 FROM tw_identity.workflow_optional_closures c WHERE c.visit_id=vid AND c.submission_id=uid);
  END IF;
 ELSIF TG_TABLE_NAME='workflow_optional_closures' AND TG_OP='INSERT' THEN
  vid:=(after_row->>'visit_id')::uuid;uid:=(after_row->>'submission_id')::uuid;unit_hold:=true;
 ELSIF TG_TABLE_NAME='workflow_step_instances' AND TG_OP='UPDATE' AND before_row->>'state' IS DISTINCT FROM after_row->>'state' THEN
  vid:=(after_row->>'visit_id')::uuid;visit_hold:=true;
 ELSIF TG_TABLE_NAME='workflow_chat_entries' AND TG_OP='INSERT' THEN
  vid:=(after_row->>'visit_id')::uuid;
  IF after_row->>'kind' IN ('submission_received','submission_accepted') THEN
   uid:=(after_row->>'submission_unit_id')::uuid;
   SELECT u.state INTO unit_state FROM tw_identity.workflow_submission_units u WHERE u.visit_id=vid AND u.id=uid AND u.org_id=org;
   unit_hold:=unit_state IN ('submitted','accepted');
   terminal:=after_row->>'kind'='submission_accepted' AND unit_state='accepted';
  ELSIF after_row->>'kind' IN ('status_changed','step_changed','group_changed') THEN
   visit_hold:=true;
  END IF;
 ELSIF TG_TABLE_NAME='workflow_transition_receipts' AND TG_OP='INSERT' THEN
  vid:=(after_row->>'visit_id')::uuid;visit_hold:=true;
  SELECT v.state INTO visit_state FROM tw_identity.workflow_visits v WHERE v.id=vid AND v.org_id=org;
  -- Only the exact terminal visit's recorded transition may release its hold.
  terminal:=visit_state IN ('transferred','approved','rejected');
 END IF;
 IF unit_hold THEN
  SELECT remaining_bytes INTO held FROM tw_identity.database_workflow_unit_completion_v1 WHERE visit_id=vid AND submission_id=uid AND org_id=org FOR UPDATE;
  IF FOUND THEN
   consumed:=least(delta,held);IF terminal THEN released:=held-consumed;END IF;
   UPDATE tw_identity.database_workflow_unit_completion_v1 SET remaining_bytes=held-consumed-released WHERE visit_id=vid AND submission_id=uid AND org_id=org;
  END IF;
 ELSIF visit_hold THEN
  SELECT remaining_bytes INTO held FROM tw_identity.database_workflow_visit_completion_v1 WHERE visit_id=vid AND org_id=org FOR UPDATE;
  IF FOUND THEN
   consumed:=least(delta,held);IF terminal THEN released:=held-consumed;END IF;
   UPDATE tw_identity.database_workflow_visit_completion_v1 SET remaining_bytes=held-consumed-released WHERE visit_id=vid AND org_id=org;
  END IF;
 END IF;
 IF allocated<>0 OR consumed<>0 OR released<>0 THEN
  UPDATE tw_identity.organization_database_quota_v1 q SET reserved_bytes=q.reserved_bytes+allocated-consumed-released
   WHERE q.org_id=org AND q.reserved_bytes+allocated-consumed-released>=0 AND NOT q.enforcement_enabled;
  IF NOT FOUND THEN RAISE EXCEPTION 'Workflow completion aggregate unavailable' USING errcode='23514';END IF;
 END IF;
 RETURN NULL;
END $workflow$;
REVOKE ALL ON FUNCTION tw_identity.account_workflow_completion_v1() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE TRIGGER zz_workflow_completion_v1 AFTER INSERT OR UPDATE ON tw_identity.workflow_visits FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_completion_v1();
CREATE TRIGGER zz_workflow_completion_v1 AFTER INSERT OR UPDATE ON tw_identity.workflow_submission_units FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_completion_v1();
CREATE TRIGGER zz_workflow_completion_v1 AFTER INSERT OR UPDATE ON tw_identity.workflow_step_instances FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_completion_v1();
CREATE TRIGGER zz_workflow_completion_v1 AFTER INSERT OR UPDATE ON tw_identity.workflow_optional_closures FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_completion_v1();
CREATE TRIGGER zz_workflow_completion_v1 AFTER INSERT OR UPDATE ON tw_identity.workflow_chat_entries FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_completion_v1();
CREATE TRIGGER zz_workflow_completion_v1 AFTER INSERT OR UPDATE ON tw_identity.workflow_transition_receipts FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_completion_v1();
-- Workflow attachment reservation/receipt metadata remains in the actual-byte
-- meter. No binary transfer completion or object absence can be inferred.
DO $totals$
BEGIN
 IF EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 q WHERE q.reserved_bytes IS DISTINCT FROM
 (coalesce((SELECT sum(remaining_bytes) FROM tw_identity.database_attempt_completion_v1 a WHERE a.org_id=q.org_id),0)
 +coalesce((SELECT sum(remaining_bytes) FROM tw_identity.database_case_completion_v1 c WHERE c.org_id=q.org_id),0)
 +coalesce((SELECT sum(remaining_bytes) FROM tw_identity.database_workflow_visit_completion_v1 v WHERE v.org_id=q.org_id),0)
 +coalesce((SELECT sum(remaining_bytes) FROM tw_identity.database_workflow_unit_completion_v1 u WHERE u.org_id=q.org_id),0)))
 THEN RAISE EXCEPTION 'Workflow reserve aggregate mismatch';END IF;
END $totals$;
COMMIT;
