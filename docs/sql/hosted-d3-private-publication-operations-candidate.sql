-- Inactive source only. Existing review-only gate and dispatch INSERT denial stay intact.
-- No wrapper, provider call, grant, key, automatic retry, or live migration.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL timezone='UTC';
SET LOCAL datestyle='ISO, YMD';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1,
 tw_identity.workflow_attachment_attempts_v1,tw_identity.workflow_attachment_dispatch_v1,
 tw_identity.workflow_attachment_observations_v1,tw_identity.workflow_attachment_reservations
 IN SHARE ROW EXCLUSIVE MODE;
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR (SELECT array_agg(c.relname::text ORDER BY c.relname COLLATE "C") FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p')) IS DISTINCT FROM ARRAY['approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','challenge_config','challenges','committed_attachments','data_case_events','data_case_workflow','data_intake_gate','data_submissions','database_attempt_completion_v1','database_case_completion_v1','database_workflow_unit_completion_v1','database_workflow_visit_completion_v1','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','identities','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organization_database_quota_v1','organizations','principals','storage_attempt_budget_v2','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_retained_capacity_v2','workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits']
 OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p') AND (c.relowner<>'postgres'::regrole OR NOT c.relrowsecurity OR c.relforcerowsecurity OR c.relkind<>'r'))
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_transfer_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_attempts_v1)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_dispatch_v1)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_observations_v1)
 OR to_regprocedure('tw_identity.workflow_attachment_transaction_scope_v1(uuid,uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,integer,uuid,uuid,uuid,uuid,text,text)') IS NULL
 THEN RAISE EXCEPTION 'Inactive compatible D3 transaction prerequisite required';END IF;
END $preflight$;

-- Exact observation-to-attempt destination and publication relationships.
ALTER TABLE tw_identity.workflow_attachment_attempts_v1
 ADD CONSTRAINT workflow_attempt_destination_key_v1 UNIQUE(attempt_id,org_id,destination_id),
 ADD CONSTRAINT workflow_attempt_publication_key_v1 UNIQUE(attempt_id,org_id,reservation_id);
ALTER TABLE tw_identity.workflow_attachment_observations_v1
 ADD CONSTRAINT workflow_observation_destination_v1 FOREIGN KEY(attempt_id,org_id,destination_id)
 REFERENCES tw_identity.workflow_attachment_attempts_v1(attempt_id,org_id,destination_id),
 ADD CONSTRAINT workflow_observation_publication_key_v1 UNIQUE(attempt_id,org_id,operation_id,generation);
CREATE TABLE tw_identity.workflow_attachment_publications_v1(
 attachment_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 attempt_id uuid NOT NULL UNIQUE,
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 reservation_id uuid NOT NULL UNIQUE,
 operation_id uuid NOT NULL,
 generation text NOT NULL,
 visit_revision integer NOT NULL CHECK(visit_revision BETWEEN 2 AND 2147483646),
 step_revision integer NOT NULL CHECK(step_revision BETWEEN 1 AND 2147483646),
 submission_revision integer NOT NULL CHECK(submission_revision BETWEEN 2 AND 2147483646),
 published_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(attempt_id,org_id,reservation_id) REFERENCES tw_identity.workflow_attachment_attempts_v1(attempt_id,org_id,reservation_id),
 FOREIGN KEY(attempt_id,org_id,operation_id,generation) REFERENCES tw_identity.workflow_attachment_observations_v1(attempt_id,org_id,operation_id,generation)
);
ALTER TABLE tw_identity.workflow_attachment_publications_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_attachment_publications_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER workflow_publication_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_attachment_publications_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER workflow_publication_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_attachment_publications_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER workflow_publication_review_only_v1 BEFORE INSERT ON tw_identity.workflow_attachment_publications_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();

-- Internal coordination metadata; provisional single-attempt bookkeeping hold.
-- No duplicate actual-byte charge; prior D3 attempts must be empty.
CREATE TABLE tw_identity.database_workflow_transfer_completion_v1(
 attempt_id uuid PRIMARY KEY,
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 initial_bytes bigint NOT NULL CHECK(initial_bytes=69632),
 remaining_bytes bigint NOT NULL CHECK(remaining_bytes BETWEEN 0 AND initial_bytes),
 FOREIGN KEY(attempt_id,org_id) REFERENCES tw_identity.workflow_attachment_attempts_v1(attempt_id,org_id)
);
ALTER TABLE tw_identity.database_workflow_transfer_completion_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.database_workflow_transfer_completion_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER workflow_transfer_completion_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.database_workflow_transfer_completion_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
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
 WHEN p_table IN ('byos_destination_bindings','managed_destination_bindings','storage_destination_budget_v2','storage_object_identity_v2') THEN
  SELECT d.org_id INTO o FROM tw_identity.attachment_destinations d WHERE d.id=(p_row->>'destination_id')::uuid;
 WHEN p_table IN ('attachment_transfer_attempts','committed_attachments') THEN
  SELECT r.org_id INTO o FROM tw_identity.attachment_reservations r WHERE r.id=(p_row->>'reservation_id')::uuid;
 WHEN p_table IN ('storage_dispatch_v2','storage_recovery_jobs_v2') THEN
  SELECT s.org_id INTO o FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id WHERE a.attempt_id=(p_row->>'attempt_id')::uuid;
 WHEN p_table='approval_output_reservations' THEN
  SELECT s.org_id INTO o FROM tw_identity.approval_output_drafts d JOIN tw_identity.data_submissions s ON s.id=d.submission_id WHERE d.id=(p_row->>'draft_id')::uuid;
 WHEN p_table='multipart_upload_parts' THEN
  SELECT s.org_id INTO o FROM tw_identity.multipart_upload_sessions m JOIN tw_identity.data_submissions s ON s.id=m.submission_id WHERE m.id=(p_row->>'session_id')::uuid;
 WHEN p_table IN ('workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') THEN o:=(p_row->>'org_id')::uuid;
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
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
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




CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_attachment_publications_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_attachment_publications_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE FUNCTION tw_identity.account_workflow_transfer_completion_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' SET timezone='UTC' SET datestyle='ISO, YMD' AS $hold$
DECLARE held bigint;allocated bigint:=0;consumed bigint:=0;released bigint:=0;
BEGIN
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' OR TG_OP<>'INSERT'
 OR TG_TABLE_NAME NOT IN ('workflow_attachment_attempts_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1')
 THEN RAISE EXCEPTION 'Invalid workflow transfer accounting context';END IF;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=NEW.org_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Workflow quota unavailable';END IF;
 IF TG_TABLE_NAME='workflow_attachment_attempts_v1' THEN
  allocated:=69632;
  INSERT INTO tw_identity.database_workflow_transfer_completion_v1 VALUES(NEW.attempt_id,NEW.org_id,allocated,allocated);
 ELSE
  SELECT remaining_bytes INTO STRICT held FROM tw_identity.database_workflow_transfer_completion_v1 WHERE attempt_id=NEW.attempt_id AND org_id=NEW.org_id FOR UPDATE;
  consumed:=least(held,tw_identity.database_quota_row_bytes_v1(to_jsonb(NEW)));
  IF TG_TABLE_NAME='workflow_attachment_publications_v1' THEN released:=held-consumed;END IF;
  UPDATE tw_identity.database_workflow_transfer_completion_v1 SET remaining_bytes=held-consumed-released WHERE attempt_id=NEW.attempt_id AND org_id=NEW.org_id;
 END IF;
 UPDATE tw_identity.organization_database_quota_v1 SET reserved_bytes=reserved_bytes+allocated-consumed-released
 WHERE org_id=NEW.org_id AND reserved_bytes+allocated-consumed-released>=0 AND NOT enforcement_enabled;
 IF NOT FOUND THEN RAISE EXCEPTION 'Workflow transfer reserve unavailable';END IF;
 RETURN NULL;
END $hold$;
REVOKE ALL ON FUNCTION tw_identity.account_workflow_transfer_completion_v1() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER zz_workflow_transfer_completion_v1 AFTER INSERT ON tw_identity.workflow_attachment_attempts_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_transfer_completion_v1();
CREATE TRIGGER zz_workflow_transfer_completion_v1 AFTER INSERT ON tw_identity.workflow_attachment_dispatch_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_transfer_completion_v1();
CREATE TRIGGER zz_workflow_transfer_completion_v1 AFTER INSERT ON tw_identity.workflow_attachment_observations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_transfer_completion_v1();
CREATE TRIGGER zz_workflow_transfer_completion_v1 AFTER INSERT ON tw_identity.workflow_attachment_publications_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_workflow_transfer_completion_v1();

-- All routines below are private, unregistered and blocked by the prior
-- hard-off constraint. Future operation-specific signed wrappers are required.
CREATE FUNCTION tw_identity.workflow_private_request_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text)
RETURNS tw_identity.workflow_attachment_reservations
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $ctx$
DECLARE s jsonb;
BEGIN
 IF jsonb_typeof(p_request) IS DISTINCT FROM 'object' OR
 (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(p_request) k) IS DISTINCT FROM ARRAY['reservationId','scope']
 THEN RAISE EXCEPTION 'Invalid workflow request';END IF;
 s:=p_request->'scope';
 IF jsonb_typeof(s) IS DISTINCT FROM 'object' OR
 (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(s) k) IS DISTINCT FROM ARRAY['applicationId','fieldId','groupId','organizationId','stepInstanceId','stepRevision','submissionId','submissionRevision','visitId','visitRevision']
 OR EXISTS(SELECT 1 FROM jsonb_each(s) j WHERE CASE WHEN j.key IN ('stepRevision','submissionRevision','visitRevision') THEN jsonb_typeof(j.value)<>'number' ELSE jsonb_typeof(j.value)<>'string' END)
 OR jsonb_typeof(p_request->'reservationId') IS DISTINCT FROM 'string'
 THEN RAISE EXCEPTION 'Invalid workflow scope';END IF;
 RETURN tw_identity.workflow_attachment_transaction_scope_v1(
 (s->>'organizationId')::uuid,(s->>'groupId')::uuid,(s->>'applicationId')::uuid,(s->>'visitId')::uuid,
 (s->>'stepInstanceId')::uuid,(s->>'submissionId')::uuid,(s->>'fieldId')::uuid,
 (s->>'visitRevision')::integer,(s->>'stepRevision')::integer,(s->>'submissionRevision')::integer,
 (p_request->>'reservationId')::uuid,auth.uid(),(auth.jwt()->>'session_id')::uuid,p_destination,p_mode,p_fingerprint);
END $ctx$;
CREATE FUNCTION tw_identity.workflow_private_claim_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $claim$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_attachment_attempts_v1%rowtype;
BEGIN
 r:=tw_identity.workflow_private_request_v1(p_request,p_destination,p_mode,p_fingerprint);
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_attempts_v1 WHERE reservation_id=r.id) THEN RAISE EXCEPTION 'Workflow attempt already exists' USING errcode='40001';END IF;
 INSERT INTO tw_identity.workflow_attachment_attempts_v1(attempt_id,reservation_id,org_id,actor_id,session_id,object_id,destination_id,field_id)
 VALUES(gen_random_uuid(),r.id,r.org_id,auth.uid(),(auth.jwt()->>'session_id')::uuid,r.object_id,r.destination_id,r.field_id) RETURNING * INTO a;
 RETURN jsonb_build_object('request',p_request,'attemptId',a.attempt_id,'actorId',a.actor_id,'sessionId',a.session_id,
 'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,'objectId',r.object_id,
 'bytes',r.expected_bytes,'mime',r.expected_mime,'sha256',r.expected_sha256,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint);
END $claim$;
CREATE FUNCTION tw_identity.workflow_private_attempt_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid)
RETURNS tw_identity.workflow_attachment_reservations LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $attempt$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;
BEGIN
 r:=tw_identity.workflow_private_request_v1(p_request,p_destination,p_mode,p_fingerprint);
 IF NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_attempts_v1 a WHERE a.attempt_id=p_attempt AND a.reservation_id=r.id AND a.org_id=r.org_id AND a.actor_id=auth.uid() AND a.session_id::text=auth.jwt()->>'session_id' AND a.destination_id=r.destination_id AND a.object_id=r.object_id)
 THEN RAISE EXCEPTION 'Workflow attempt denied' USING errcode='42501';END IF;
 RETURN r;
END $attempt$;
CREATE FUNCTION tw_identity.workflow_private_spend_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid,p_operation uuid,p_intent text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $spend$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;
BEGIN
 r:=tw_identity.workflow_private_attempt_v1(p_request,p_destination,p_mode,p_fingerprint,p_attempt);
 IF p_operation IS NULL OR p_intent IS NULL OR p_intent!~'^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'Invalid workflow intent';END IF;
 PERFORM tw_identity.storage_check_budget_v2(r.destination_id,0,0);
 INSERT INTO tw_identity.workflow_attachment_dispatch_v1(operation_id,attempt_id,org_id,intent_digest) VALUES(p_operation,p_attempt,r.org_id,p_intent);
 RETURN true;
END $spend$;
CREATE FUNCTION tw_identity.workflow_private_observe_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid,p_operation uuid,p_intent text,p_generation text,p_result text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $observe$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;
BEGIN
 r:=tw_identity.workflow_private_attempt_v1(p_request,p_destination,p_mode,p_fingerprint,p_attempt);
 IF p_generation IS NULL OR p_generation!~'^[A-Za-z0-9._-]{1,512}$' OR p_result IS NULL OR p_result!~'^[0-9a-f]{64}$'
 OR NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_dispatch_v1 WHERE operation_id=p_operation AND attempt_id=p_attempt AND org_id=r.org_id AND intent_digest=p_intent)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 WHERE destination_id=r.destination_id AND (generation=p_generation OR provider_session=p_generation))
 THEN RAISE EXCEPTION 'Workflow observation denied';END IF;
 -- Future wrapper must prove positive provider provenance. This asymmetric
 -- collision check is not yet a common generation registry.
 INSERT INTO tw_identity.workflow_attachment_observations_v1(operation_id,attempt_id,org_id,intent_digest,destination_id,generation,result_digest)
 VALUES(p_operation,p_attempt,r.org_id,p_intent,r.destination_id,p_generation,p_result);
 RETURN true;
END $observe$;
CREATE FUNCTION tw_identity.workflow_private_stored_target_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $stored$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;o tw_identity.workflow_attachment_observations_v1%rowtype;
BEGIN
 r:=tw_identity.workflow_private_attempt_v1(p_request,p_destination,p_mode,p_fingerprint,p_attempt);
 SELECT * INTO STRICT o FROM tw_identity.workflow_attachment_observations_v1 WHERE attempt_id=p_attempt AND org_id=r.org_id AND destination_id=r.destination_id;
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 WHERE attempt_id=p_attempt) THEN RAISE EXCEPTION 'Workflow already published';END IF;
 RETURN jsonb_build_object('scope',p_request->'scope','reservationId',r.id,'attemptId',p_attempt,'actorId',auth.uid(),'sessionId',auth.jwt()->>'session_id',
 'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,'objectId',r.object_id,'generation',o.generation,
 'bytes',r.expected_bytes,'mime',r.expected_mime,'sha256',r.expected_sha256,'expiresAt',floor(extract(epoch from r.expires_at)*1000)::bigint,'state','stored');
END $stored$;
CREATE FUNCTION tw_identity.workflow_private_publish_v1(p_request jsonb,p_destination uuid,p_mode text,p_fingerprint text,p_attempt uuid,p_generation text,p_bytes bigint,p_sha256 text,p_mime text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $publish$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;o tw_identity.workflow_attachment_observations_v1%rowtype;
 p tw_identity.workflow_attachment_publications_v1%rowtype;
BEGIN
 r:=tw_identity.workflow_private_attempt_v1(p_request,p_destination,p_mode,p_fingerprint,p_attempt);
 SELECT * INTO STRICT o FROM tw_identity.workflow_attachment_observations_v1 WHERE attempt_id=p_attempt AND org_id=r.org_id AND destination_id=r.destination_id;
 IF (p_generation,p_bytes,p_sha256,p_mime) IS DISTINCT FROM (o.generation,r.expected_bytes,r.expected_sha256,r.expected_mime)
 OR greatest(r.visit_revision::bigint+2,r.submission_revision::bigint+2)>2147483646 THEN RAISE EXCEPTION 'Workflow publication evidence denied';END IF;
 -- Future signed wrapper must bind exact independently verified readback.
 -- Atomic insert/revision changes; no replay success or release of object charge.
 INSERT INTO tw_identity.workflow_attachment_publications_v1(attempt_id,org_id,reservation_id,operation_id,generation,visit_revision,step_revision,submission_revision)
 VALUES(p_attempt,r.org_id,r.id,o.operation_id,o.generation,r.visit_revision+2,r.step_revision,r.submission_revision+2) RETURNING * INTO p;
 UPDATE tw_identity.workflow_submission_units SET revision=p.submission_revision WHERE id=r.submission_id AND visit_id=r.visit_id AND org_id=r.org_id AND revision=r.submission_revision+1;
 IF NOT FOUND THEN RAISE EXCEPTION 'Workflow publication unit conflict' USING errcode='40001';END IF;
 UPDATE tw_identity.workflow_visits SET revision=p.visit_revision WHERE id=r.visit_id AND org_id=r.org_id AND revision=r.visit_revision+1;
 IF NOT FOUND THEN RAISE EXCEPTION 'Workflow publication visit conflict' USING errcode='40001';END IF;
 RETURN jsonb_build_object('attachmentId',p.attachment_id,'reservationId',r.id,'submissionId',r.submission_id,'fieldId',r.field_id,
 'visitRevision',p.visit_revision,'stepRevision',p.step_revision,'submissionRevision',p.submission_revision,'bytes',r.expected_bytes,'mime',r.expected_mime,'state','committed');
END $publish$;
REVOKE ALL ON FUNCTION
 tw_identity.workflow_private_request_v1(jsonb,uuid,text,text),
 tw_identity.workflow_private_claim_v1(jsonb,uuid,text,text),
 tw_identity.workflow_private_attempt_v1(jsonb,uuid,text,text,uuid),
 tw_identity.workflow_private_spend_v1(jsonb,uuid,text,text,uuid,uuid,text),
 tw_identity.workflow_private_observe_v1(jsonb,uuid,text,text,uuid,uuid,text,text,text),
 tw_identity.workflow_private_stored_target_v1(jsonb,uuid,text,text,uuid),
 tw_identity.workflow_private_publish_v1(jsonb,uuid,text,text,uuid,text,bigint,text,text)
 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
COMMIT;
