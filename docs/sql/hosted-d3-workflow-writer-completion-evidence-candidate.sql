-- Inactive storage and accounting review only. The evidence table cannot
-- accept even a privileged INSERT until a separate admission review.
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
 OR to_regprocedure('tw_identity.workflow_writer_drain_inventory_v1(uuid)') IS NULL
 OR to_regclass('tw_identity.workflow_unspent_retirements_v1') IS NULL
 OR to_regprocedure('tw_identity.database_quota_row_bytes_v1(jsonb)') IS NULL
 THEN RAISE EXCEPTION 'Inactive writer completion prerequisites required';END IF;
END $guard$;

-- Canonical admission metadata for the private review parser. The original
-- attempt actor/session are bound by existing single and multipart spend
-- functions. The spend timestamp is floored to Unix epoch milliseconds.
CREATE FUNCTION tw_identity.workflow_writer_completion_admissions_v1(p_job uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $admissions$
DECLARE inventory jsonb;a tw_identity.workflow_attachment_attempts_v1%rowtype;operations jsonb;
BEGIN
 inventory:=tw_identity.workflow_writer_drain_inventory_v1(p_job);
 -- That function checks the review context, all-off flags, object identity,
 -- current binding, freeze triggers and acquires the canonical budget lock.
 SELECT * INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1
 WHERE attempt_id=(inventory->>'attemptId')::uuid AND org_id=(inventory->>'organizationId')::uuid
 AND destination_id=(inventory->>'destinationId')::uuid AND object_id=(inventory->>'objectId')::uuid
 AND reservation_id=(inventory->>'reservationId')::uuid;
 SELECT coalesce(jsonb_agg(jsonb_build_object('operationId',d.operation_id,'admittedAt',floor(extract(epoch FROM d.spent_at)*1000)::bigint) ORDER BY d.seq),'[]'::jsonb)
 INTO operations FROM (
  SELECT s.operation_id,s.spent_at,1 AS seq FROM tw_identity.workflow_attachment_dispatch_v1 s
   WHERE s.attempt_id=a.attempt_id AND s.org_id=a.org_id AND a.transfer_kind='single'
  UNION ALL
  SELECT m.operation_id,m.spent_at,m.sequence FROM tw_identity.workflow_multipart_dispatch_v1 m
   WHERE m.attempt_id=a.attempt_id AND m.org_id=a.org_id AND m.destination_id=a.destination_id AND a.transfer_kind='multipart'
 ) d;
 IF jsonb_array_length(operations)<>jsonb_array_length(inventory->'operations')
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(operations) WITH ORDINALITY x(item,ordinal)
  WHERE x.item->>'operationId' IS DISTINCT FROM inventory->'operations'->((x.ordinal-1)::integer)->>'operationId')
 THEN RAISE EXCEPTION 'Writer admission inventory changed';END IF;
 RETURN jsonb_build_object('writerPrincipalId',a.actor_id,'writerSessionId',a.session_id,'operations',operations);
END $admissions$;
REVOKE ALL ON FUNCTION tw_identity.workflow_writer_completion_admissions_v1(uuid) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;

-- Proposed durable receipt storage. No writer path, issuer, signing key,
-- or grant. The closed constraint is intentional and must not be relaxed
-- until cross-ledger binding, signature ingestion, replay and capacity review.
CREATE TABLE tw_identity.workflow_writer_completion_evidence_v1(
 operation_id uuid PRIMARY KEY,
 job_id uuid NOT NULL REFERENCES tw_identity.workflow_recovery_jobs_v1(job_id),
 attempt_id uuid NOT NULL,org_id uuid NOT NULL,destination_id uuid NOT NULL,
 sequence integer NOT NULL CHECK(sequence BETWEEN 1 AND 4),
 intent_digest text NOT NULL CHECK(intent_digest~'^[a-f0-9]{64}$'),
 collector_id uuid NOT NULL,
 receipt_digest text NOT NULL UNIQUE CHECK(receipt_digest~'^[a-f0-9]{64}$'),
 payload text NOT NULL CHECK(octet_length(convert_to(payload,'UTF8')) BETWEEN 1 AND 2048),
 signature text NOT NULL CHECK(signature~'^[A-Za-z0-9_-]{86}$'),
 stored_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(attempt_id,sequence),
 FOREIGN KEY(attempt_id,org_id,destination_id) REFERENCES tw_identity.workflow_attachment_attempts_v1(attempt_id,org_id,destination_id),
 CONSTRAINT workflow_writer_completion_review_only_v1 CHECK(false)
);
ALTER TABLE tw_identity.workflow_writer_completion_evidence_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_writer_completion_evidence_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER writer_completion_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_writer_completion_evidence_v1
 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER writer_completion_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_writer_completion_evidence_v1
 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();

-- Extend the latest reviewed canonical quota functions only by adding the
-- new relation to their allowlists. Do not alter reserve consumption or
-- release, enforcement semantics, or existing table mappings.
CREATE OR REPLACE FUNCTION tw_identity.database_quota_scope_v1(p_table text,p_row jsonb)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $scope$
DECLARE o uuid;
BEGIN
 IF p_row IS NULL OR jsonb_typeof(p_row)<>'object' THEN RAISE EXCEPTION 'Invalid quota row' USING errcode='23514';END IF;
 CASE
 WHEN p_table='organizations' THEN o:=(p_row->>'id')::uuid;
 WHEN p_table IN ('approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','audit','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','memberships') THEN o:=(p_row->>'org_id')::uuid;
 WHEN p_table IN ('approval_output_drafts','approval_output_releases','data_case_events','data_case_workflow','multipart_upload_sessions','storage_attempts_v2') THEN
  SELECT s.org_id INTO o FROM tw_identity.data_submissions s WHERE s.id=(p_row->>'submission_id')::uuid;
 WHEN p_table IN ('byos_destination_bindings','managed_destination_bindings','storage_destination_budget_v2','storage_generation_identity_v1','storage_object_identity_v2') THEN
  SELECT d.org_id INTO o FROM tw_identity.attachment_destinations d WHERE d.id=(p_row->>'destination_id')::uuid;
 WHEN p_table IN ('attachment_transfer_attempts','committed_attachments') THEN
  SELECT r.org_id INTO o FROM tw_identity.attachment_reservations r WHERE r.id=(p_row->>'reservation_id')::uuid;
 WHEN p_table IN ('storage_dispatch_v2','storage_recovery_jobs_v2') THEN
  SELECT s.org_id INTO o FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id WHERE a.attempt_id=(p_row->>'attempt_id')::uuid;
 WHEN p_table='approval_output_reservations' THEN
  SELECT s.org_id INTO o FROM tw_identity.approval_output_drafts d JOIN tw_identity.data_submissions s ON s.id=d.submission_id WHERE d.id=(p_row->>'draft_id')::uuid;
 WHEN p_table='multipart_upload_parts' THEN
  SELECT s.org_id INTO o FROM tw_identity.multipart_upload_sessions m JOIN tw_identity.data_submissions s ON s.id=m.submission_id WHERE m.id=(p_row->>'session_id')::uuid;
 WHEN p_table IN ('workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_owner_deletions','workflow_recovery_jobs_v1','workflow_recovery_renewals_v1','workflow_recovery_rechecks_v1','workflow_recovery_recheck_opens_v1','workflow_removal_evidence_v1','workflow_attachment_retirements_v1','workflow_unspent_retirements_v1','workflow_writer_completion_evidence_v1','workflow_recovery_opens_v1','workflow_recovery_evidence_v1','workflow_removal_approvals_v1','workflow_removal_spends_v1','workflow_removal_terminals_v1','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') THEN o:=(p_row->>'org_id')::uuid;
 WHEN p_table='workflow_optional_closures' THEN
  SELECT u.org_id INTO o FROM tw_identity.workflow_submission_units u
   WHERE u.visit_id=(p_row->>'visit_id')::uuid AND u.id=(p_row->>'submission_id')::uuid;
 WHEN p_table='workflow_attachment_reservation_receipts' THEN
  SELECT r.org_id INTO o FROM tw_identity.workflow_attachment_reservations r WHERE r.id=(p_row->>'reservation_id')::uuid;
 ELSE RAISE EXCEPTION 'Unmapped quota relation' USING errcode='23514';
 END CASE;
 IF o IS NULL AND NOT (p_table='audit' AND p_row ? 'org_id' AND p_row->'org_id'='null'::jsonb) THEN RAISE EXCEPTION 'Missing quota organization' USING errcode='23514';END IF;
 RETURN o;
END $scope$;
CREATE OR REPLACE FUNCTION tw_identity.account_database_quota_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO, YMD'
AS $function$
DECLARE before_row jsonb;after_row jsonb;old_org uuid;new_org uuid;org uuid;delta bigint;aid uuid;remaining bigint;allocated bigint:=0;consumed bigint:=0;released bigint:=0;sid uuid;case_reserve boolean:=false;case_finish boolean:=false;aux_attempt uuid;
BEGIN
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_generation_identity_v1','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_optional_closures','workflow_owner_deletions','workflow_recovery_jobs_v1','workflow_recovery_renewals_v1','workflow_recovery_rechecks_v1','workflow_recovery_recheck_opens_v1','workflow_removal_evidence_v1','workflow_attachment_retirements_v1','workflow_unspent_retirements_v1','workflow_writer_completion_evidence_v1','workflow_recovery_opens_v1','workflow_recovery_evidence_v1','workflow_removal_approvals_v1','workflow_removal_spends_v1','workflow_removal_terminals_v1','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
 -- Organization deletion is governed by existing domain foreign keys and
 -- authorization. Its quota row is removed by the FK; do not recreate it.
 IF TG_TABLE_NAME='organizations' AND TG_OP='DELETE' THEN RETURN NULL;END IF;
 IF TG_OP IN ('UPDATE','DELETE') THEN before_row:=to_jsonb(OLD);old_org:=tw_identity.database_quota_scope_v1(TG_TABLE_NAME,before_row);END IF;
 IF TG_OP IN ('INSERT','UPDATE') THEN after_row:=to_jsonb(NEW);new_org:=tw_identity.database_quota_scope_v1(TG_TABLE_NAME,after_row);END IF;
 IF TG_OP='UPDATE' AND old_org IS DISTINCT FROM new_org THEN RAISE EXCEPTION 'Organization quota scope cannot change' USING errcode='23514';END IF;
 org:=coalesce(new_org,old_org);
 IF org IS NULL THEN RETURN NULL;END IF;
 delta:=coalesce(tw_identity.database_quota_row_bytes_v1(after_row),0)-coalesce(tw_identity.database_quota_row_bytes_v1(before_row),0);
 IF TG_TABLE_NAME='organizations' AND TG_OP='INSERT' THEN INSERT INTO tw_identity.organization_database_quota_v1(org_id) VALUES(org);END IF;
 -- Canonical attempt and dispatch rows draw down their own durable completion
 -- reserve. Other lifecycle rows still need explicit integration before hard
 -- enforcement can be enabled. Do not release unknown work on timeout.
 IF TG_TABLE_NAME IN ('storage_attempts_v2','storage_dispatch_v2') THEN
  aid:=coalesce((after_row->>'attempt_id')::uuid,(before_row->>'attempt_id')::uuid);
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Organization quota unavailable' USING errcode='23514';END IF;
  IF TG_TABLE_NAME='storage_attempts_v2' AND TG_OP='INSERT' THEN
   allocated:=65536::bigint+4096::bigint*(CASE WHEN after_row->>'transfer_kind'='multipart' THEN (after_row->>'part_count')::bigint+2 ELSE 1 END);
   IF allocated NOT BETWEEN 69632 AND 41033728 THEN RAISE EXCEPTION 'Invalid completion reserve geometry' USING errcode='23514';END IF;
   INSERT INTO tw_identity.database_attempt_completion_v1(attempt_id,org_id,initial_bytes,remaining_bytes) VALUES(aid,org,allocated,allocated);
  END IF;
  SELECT remaining_bytes INTO STRICT remaining FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=aid AND org_id=org FOR UPDATE;
  consumed:=least(greatest(delta,0),remaining);
  IF TG_TABLE_NAME='storage_attempts_v2' AND TG_OP='UPDATE' AND before_row->>'published_at' IS NULL AND after_row->>'published_at' IS NOT NULL THEN
   released:=remaining-consumed;
  END IF;
  UPDATE tw_identity.database_attempt_completion_v1 SET remaining_bytes=remaining-consumed-released WHERE attempt_id=aid;
 END IF;
 -- Attribute exact auxiliary receipt rows to the original canonical attempt.
 -- Claim creation occurs before the canonical attempt row, so that initial
 -- charge is ordinary admission; only post-claim growth can consume its hold.
 IF TG_TABLE_NAME='attachment_transfer_attempts' AND TG_OP='UPDATE' THEN
  IF before_row->>'state' IS DISTINCT FROM after_row->>'state' OR before_row->>'generation' IS DISTINCT FROM after_row->>'generation' THEN
   SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
    WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.applicant_reservation_id=(after_row->>'reservation_id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
  END IF;
 ELSIF TG_TABLE_NAME='committed_attachments' AND TG_OP='INSERT' THEN
  SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
   WHERE a.applicant_reservation_id=(after_row->>'reservation_id')::uuid AND a.phase='stored' AND a.published_at IS NULL AND a.cleaned_at IS NULL;
 ELSIF TG_TABLE_NAME='approval_output_reservations' AND TG_OP='UPDATE' THEN
  IF (before_row->>'generation' IS NULL AND after_row->>'generation' IS NOT NULL)
   OR (before_row->>'committed_at' IS NULL AND after_row->>'committed_at' IS NOT NULL) THEN
   SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
    WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.output_reservation_id=(after_row->>'id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
  END IF;
 ELSIF TG_TABLE_NAME='storage_recovery_jobs_v2' AND TG_OP IN ('INSERT','UPDATE') THEN
  SELECT a.attempt_id INTO aux_attempt FROM tw_identity.storage_attempts_v2 a
   WHERE a.attempt_id=(after_row->>'attempt_id')::uuid AND a.published_at IS NULL AND a.cleaned_at IS NULL;
 END IF;
 IF aux_attempt IS NOT NULL AND delta>0 THEN
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  SELECT remaining_bytes INTO STRICT remaining FROM tw_identity.database_attempt_completion_v1 WHERE attempt_id=aux_attempt AND org_id=org FOR UPDATE;
  consumed:=least(delta,remaining);
  UPDATE tw_identity.database_attempt_completion_v1 SET remaining_bytes=remaining-consumed WHERE attempt_id=aux_attempt;
 END IF;
 -- Case reserves are deliberately separate from provider attempt reserves.
 -- Metadata edits, new attachments, form edits and unrelated audit events
 -- cannot draw down a case's completion budget.
 IF TG_TABLE_NAME='data_submissions' THEN
  sid:=coalesce((after_row->>'id')::uuid,(before_row->>'id')::uuid);
  IF TG_OP='INSERT' THEN
   IF after_row->>'status'='draft' THEN
    allocated:=32768;
    PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
    INSERT INTO tw_identity.database_case_completion_v1(submission_id,org_id,initial_bytes,remaining_bytes) VALUES(sid,org,allocated,allocated);
   END IF;
  ELSIF TG_OP='UPDATE' AND before_row->>'status'='draft' AND after_row->>'status' IN ('submitted','discarded') THEN
   case_reserve:=true;
  END IF;
 ELSIF TG_TABLE_NAME IN ('data_case_events','data_case_workflow') THEN
  sid:=coalesce((after_row->>'submission_id')::uuid,(before_row->>'submission_id')::uuid);
  case_reserve:=true;
 ELSIF TG_TABLE_NAME='audit' AND TG_OP='INSERT' AND after_row->>'event' IN ('data_submission_received','data_draft_discarded','data_case_start_review','data_case_approve','data_case_reject','data_case_close') THEN
  sid:=(after_row->>'target_id')::uuid;
  case_reserve:=true;
  case_finish:=after_row->>'event' IN ('data_draft_discarded','data_case_close');
 END IF;
 IF case_reserve THEN
  PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
  SELECT remaining_bytes INTO remaining FROM tw_identity.database_case_completion_v1 WHERE submission_id=sid AND org_id=org FOR UPDATE;
  IF FOUND THEN
   consumed:=least(greatest(delta,0),remaining);
   IF case_finish THEN released:=remaining-consumed;END IF;
   UPDATE tw_identity.database_case_completion_v1 SET remaining_bytes=remaining-consumed-released WHERE submission_id=sid;
  ELSIF EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=org AND enforcement_enabled) THEN
   RAISE EXCEPTION 'Case completion reserve unavailable' USING errcode='23514';
  END IF;
 END IF;
 IF delta=0 AND allocated=0 AND consumed=0 AND released=0 THEN RETURN NULL;END IF;
 UPDATE tw_identity.organization_database_quota_v1 q SET used_bytes=q.used_bytes+delta,reserved_bytes=q.reserved_bytes+allocated-consumed-released
 WHERE q.org_id=org AND q.used_bytes+delta>=0
 AND q.reserved_bytes+allocated-consumed-released>=0
 AND (delta+allocated-consumed-released<=0 OR NOT q.enforcement_enabled OR (q.limit_bytes IS NOT NULL AND q.used_bytes+q.reserved_bytes+delta+allocated-consumed-released<=q.limit_bytes));
 IF NOT FOUND THEN
  RAISE EXCEPTION 'Organization database capacity unavailable' USING errcode='23514';
 END IF;
 RETURN NULL;
END $function$
;
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_writer_completion_evidence_v1
 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_writer_completion_evidence_v1
 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
COMMIT;
