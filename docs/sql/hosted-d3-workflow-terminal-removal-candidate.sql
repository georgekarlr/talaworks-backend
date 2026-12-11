-- Closed candidate: verified removal of recovered, unpublished final
-- objects ONLY. No provider calls, live grants, deployment or activation.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_attachment_attempts_v1,
 tw_identity.workflow_recovery_jobs_v1,tw_identity.workflow_recovery_evidence_v1,
 tw_identity.database_workflow_transfer_completion_v1,tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p'))<>72
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_recovery_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_jobs_v1)
 THEN RAISE EXCEPTION 'Inactive removal prerequisite required';END IF;
END $preflight$;
ALTER TABLE tw_identity.data_intake_gate ADD COLUMN workflow_attachment_removal_enabled boolean NOT NULL DEFAULT false,
 ADD CONSTRAINT workflow_attachment_removal_review_only_v1 CHECK(NOT workflow_attachment_removal_enabled);
-- Exact recovery evidence identity is retained even after verified removal.
ALTER TABLE tw_identity.workflow_recovery_evidence_v1 ADD CONSTRAINT workflow_recovery_provider_key_v1 UNIQUE(job_id,org_id,provider_id);
ALTER TABLE tw_identity.workflow_attachment_attempts_v1 ADD CONSTRAINT workflow_removal_reservation_key_v1 UNIQUE(attempt_id,org_id,reservation_id,destination_id);
CREATE TABLE tw_identity.workflow_removal_approvals_v1(
 job_id uuid PRIMARY KEY,attempt_id uuid NOT NULL UNIQUE,org_id uuid NOT NULL,reservation_id uuid NOT NULL UNIQUE,destination_id uuid NOT NULL,
 provider_id text NOT NULL,approved_by uuid NOT NULL REFERENCES tw_identity.principals(id),operator_id uuid NOT NULL REFERENCES tw_identity.principals(id),
 approved_at timestamptz NOT NULL DEFAULT clock_timestamp(),expires_at timestamptz NOT NULL,
 CHECK(approved_by<>operator_id AND expires_at>approved_at AND expires_at<=approved_at+interval '10 minutes'),
 UNIQUE(job_id,org_id,operator_id),UNIQUE(job_id,attempt_id,org_id,reservation_id,destination_id,provider_id),
 FOREIGN KEY(job_id,org_id,provider_id) REFERENCES tw_identity.workflow_recovery_evidence_v1(job_id,org_id,provider_id),
 FOREIGN KEY(attempt_id,org_id,reservation_id,destination_id) REFERENCES tw_identity.workflow_attachment_attempts_v1(attempt_id,org_id,reservation_id,destination_id)
);
CREATE TABLE tw_identity.workflow_removal_spends_v1(
 job_id uuid PRIMARY KEY,org_id uuid NOT NULL,operator_id uuid NOT NULL,operator_session uuid NOT NULL,
 operation_id uuid NOT NULL UNIQUE,intent_digest text NOT NULL CHECK(intent_digest~'^[a-f0-9]{64}$'),spent_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(job_id,org_id,operator_id,operator_session,operation_id,intent_digest),
 FOREIGN KEY(job_id,org_id,operator_id) REFERENCES tw_identity.workflow_removal_approvals_v1(job_id,org_id,operator_id)
);
CREATE TABLE tw_identity.workflow_removal_terminals_v1(
 job_id uuid PRIMARY KEY,attempt_id uuid NOT NULL UNIQUE,org_id uuid NOT NULL,reservation_id uuid NOT NULL UNIQUE,destination_id uuid NOT NULL,provider_id text NOT NULL,
 operator_id uuid NOT NULL,operator_session uuid NOT NULL,operation_id uuid NOT NULL,intent_digest text NOT NULL,
 evidence_digest text NOT NULL CHECK(evidence_digest~'^[a-f0-9]{64}$'),verified_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(job_id,attempt_id,org_id,reservation_id,destination_id,provider_id) REFERENCES tw_identity.workflow_removal_approvals_v1(job_id,attempt_id,org_id,reservation_id,destination_id,provider_id),
 FOREIGN KEY(job_id,org_id,operator_id,operator_session,operation_id,intent_digest) REFERENCES tw_identity.workflow_removal_spends_v1(job_id,org_id,operator_id,operator_session,operation_id,intent_digest)
);
ALTER TABLE tw_identity.workflow_removal_approvals_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_removal_approvals_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER removal_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_removal_approvals_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER removal_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_removal_approvals_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER removal_review_only_v1 BEFORE INSERT ON tw_identity.workflow_removal_approvals_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_identity.workflow_removal_spends_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_removal_spends_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER removal_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_removal_spends_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER removal_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_removal_spends_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER removal_review_only_v1 BEFORE INSERT ON tw_identity.workflow_removal_spends_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_identity.workflow_removal_terminals_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_removal_terminals_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER removal_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_removal_terminals_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER removal_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_removal_terminals_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER removal_review_only_v1 BEFORE INSERT ON tw_identity.workflow_removal_terminals_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
-- Recovery inspection is not authorization for removal. Require an
-- independently confirmed owner decision, and revalidate both actors.
CREATE FUNCTION tw_identity.workflow_removal_scope_v1(p_job uuid)
RETURNS tw_identity.workflow_attachment_reservations LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;e tw_identity.workflow_recovery_evidence_v1%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;op jsonb;
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_removal_enabled)
 THEN RAISE EXCEPTION 'Removal unavailable' USING errcode='42501';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=p_job FOR UPDATE;
 SELECT * INTO STRICT e FROM tw_identity.workflow_recovery_evidence_v1 WHERE job_id=j.job_id;
 r:=tw_identity.workflow_recovery_scope_v1(j.attempt_id,j.approved_by,j.operator_id);
 op:=tw_identity.workflow_recovery_pending_v1(j.attempt_id);
 IF (op->>'operationId',op->>'intentDigest') IS DISTINCT FROM (j.operation_id::text,j.intent_digest)
 OR op->>'action' NOT IN ('put','finish')
 OR NOT EXISTS(SELECT 1 FROM tw_identity.storage_generation_identity_v1 i WHERE i.destination_id=r.destination_id AND i.provider_identifier=e.provider_id AND i.workflow_attempt_id=j.attempt_id AND i.d2_attempt_id IS NULL)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_removal_terminals_v1 t WHERE t.job_id=j.job_id)
 THEN RAISE EXCEPTION 'Removal requires exact recovered final object' USING errcode='42501';END IF;
 RETURN r;
END $f$;
CREATE FUNCTION tw_identity.workflow_removal_approve_v1(p_job uuid,p_confirm boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE j tw_identity.workflow_recovery_jobs_v1%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;e tw_identity.workflow_recovery_evidence_v1%rowtype;
BEGIN
 IF p_confirm IS DISTINCT FROM true THEN RAISE EXCEPTION 'Confirmation required';END IF;
 r:=tw_identity.workflow_removal_scope_v1(p_job);
 SELECT * INTO STRICT j FROM tw_identity.workflow_recovery_jobs_v1 WHERE job_id=p_job;
 SELECT * INTO STRICT e FROM tw_identity.workflow_recovery_evidence_v1 WHERE job_id=p_job;
 IF tw_identity.actor() IS DISTINCT FROM j.approved_by THEN RAISE EXCEPTION 'Removal approval denied';END IF;
 INSERT INTO tw_identity.workflow_removal_approvals_v1(job_id,attempt_id,org_id,reservation_id,destination_id,provider_id,approved_by,operator_id,expires_at)
 VALUES(j.job_id,j.attempt_id,r.org_id,r.id,r.destination_id,e.provider_id,j.approved_by,j.operator_id,clock_timestamp()+interval '9 minutes');
 RETURN jsonb_build_object('jobId',j.job_id,'status','removal-approved-held');
END $f$;
CREATE FUNCTION tw_identity.workflow_removal_target_v1(p_job uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_removal_approvals_v1%rowtype;
BEGIN
 r:=tw_identity.workflow_removal_scope_v1(p_job);
 SELECT * INTO STRICT a FROM tw_identity.workflow_removal_approvals_v1 WHERE job_id=p_job FOR UPDATE;
 IF a.operator_id IS DISTINCT FROM tw_identity.actor() OR a.expires_at<=clock_timestamp()
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_removal_spends_v1 WHERE job_id=p_job)
 THEN RAISE EXCEPTION 'Removal target unavailable';END IF;
 RETURN jsonb_build_object('jobId',a.job_id,'attemptId',a.attempt_id,'reservationId',r.id,'objectId',r.object_id,
 'destinationId',r.destination_id,'mode',r.binding_mode,'fingerprint',r.binding_fingerprint,'generation',a.provider_id,
 'expiresAt',floor(extract(epoch from a.expires_at)*1000)::bigint);
END $f$;
CREATE FUNCTION tw_identity.workflow_removal_spend_v1(p_job uuid,p_operation uuid,p_intent text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE a tw_identity.workflow_removal_approvals_v1%rowtype;
BEGIN
 PERFORM tw_identity.workflow_removal_target_v1(p_job);
 SELECT * INTO STRICT a FROM tw_identity.workflow_removal_approvals_v1 WHERE job_id=p_job;
 INSERT INTO tw_identity.workflow_removal_spends_v1(job_id,org_id,operator_id,operator_session,operation_id,intent_digest)
 VALUES(a.job_id,a.org_id,a.operator_id,(auth.jwt()->>'session_id')::uuid,p_operation,p_intent);
 RETURN true;
END $f$;
-- Only a future trusted, signed dedicated cleanup adapter can attest
-- positive delete acknowledgment AND exact post-delete absence. SQL
-- cannot independently prove provider absence. No release from lists alone.
CREATE FUNCTION tw_identity.workflow_removal_terminal_v1(p_job uuid,p_operation uuid,p_intent text,p_generation text,p_evidence text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_removal_approvals_v1%rowtype;s tw_identity.workflow_removal_spends_v1%rowtype;
BEGIN
 r:=tw_identity.workflow_removal_scope_v1(p_job);
 SELECT * INTO STRICT a FROM tw_identity.workflow_removal_approvals_v1 WHERE job_id=p_job FOR UPDATE;
 SELECT * INTO STRICT s FROM tw_identity.workflow_removal_spends_v1 WHERE job_id=p_job;
 IF a.operator_id IS DISTINCT FROM tw_identity.actor() OR s.operator_session::text IS DISTINCT FROM auth.jwt()->>'session_id'
 OR a.expires_at<=clock_timestamp() OR (s.operation_id,s.intent_digest,a.provider_id) IS DISTINCT FROM (p_operation,p_intent,p_generation)
 THEN RAISE EXCEPTION 'Removal evidence denied';END IF;
 INSERT INTO tw_identity.workflow_removal_terminals_v1(job_id,attempt_id,org_id,reservation_id,destination_id,provider_id,operator_id,operator_session,operation_id,intent_digest,evidence_digest)
 VALUES(a.job_id,a.attempt_id,a.org_id,r.id,r.destination_id,a.provider_id,s.operator_id,s.operator_session,s.operation_id,s.intent_digest,p_evidence);
 RETURN true;
END $f$;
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
 WHEN p_table IN ('workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_owner_deletions','workflow_recovery_jobs_v1','workflow_recovery_opens_v1','workflow_recovery_evidence_v1','workflow_removal_approvals_v1','workflow_removal_spends_v1','workflow_removal_terminals_v1','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') THEN o:=(p_row->>'org_id')::uuid;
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
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_generation_identity_v1','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_optional_closures','workflow_owner_deletions','workflow_recovery_jobs_v1','workflow_recovery_opens_v1','workflow_recovery_evidence_v1','workflow_removal_approvals_v1','workflow_removal_spends_v1','workflow_removal_terminals_v1','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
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









-- The ordinary quota meter charges new records. This separate trigger
-- settles ONLY the unused completion reserve, never modifies used_bytes.
CREATE FUNCTION tw_identity.workflow_removal_settle_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE held bigint;
BEGIN
 IF TG_RELID<>'tw_identity.workflow_removal_terminals_v1'::regclass OR TG_WHEN<>'AFTER' OR TG_OP<>'INSERT' OR TG_LEVEL<>'ROW' THEN RAISE EXCEPTION 'Invalid removal settlement';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=NEW.org_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal quota unavailable';END IF;
 SELECT remaining_bytes INTO STRICT held FROM tw_identity.database_workflow_transfer_completion_v1 WHERE attempt_id=NEW.attempt_id AND org_id=NEW.org_id FOR UPDATE;
 UPDATE tw_identity.database_workflow_transfer_completion_v1 SET remaining_bytes=0 WHERE attempt_id=NEW.attempt_id AND org_id=NEW.org_id;
 UPDATE tw_identity.organization_database_quota_v1 SET reserved_bytes=reserved_bytes-held
 WHERE org_id=NEW.org_id AND reserved_bytes>=held AND NOT enforcement_enabled;
 IF NOT FOUND THEN RAISE EXCEPTION 'Removal reserve unavailable';END IF;
 RETURN NULL;
END $f$;
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_removal_approvals_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_removal_approvals_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_removal_spends_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_removal_spends_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_removal_terminals_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_removal_terminals_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_workflow_removal_settle_v1 AFTER INSERT ON tw_identity.workflow_removal_terminals_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_removal_settle_v1();
create or replace function tw_identity.destination_charged_bytes(p_destination uuid) returns numeric
language sql stable security definer set search_path='' as $$
 select coalesce((select sum(expected_bytes) from tw_identity.attachment_reservations where destination_id=p_destination and released_at is null),0)
 + coalesce((select sum(expected_bytes) from tw_identity.approval_output_reservations where destination_id=p_destination and released_at is null),0)
 + coalesce((select sum(expected_bytes) from tw_identity.workflow_attachment_reservations r where r.destination_id=p_destination and not exists(select 1 from tw_identity.workflow_attachment_cancellations_v1 c where c.reservation_id=r.id) and not exists(select 1 from tw_identity.workflow_removal_terminals_v1 t join tw_identity.database_workflow_transfer_completion_v1 h on h.attempt_id=t.attempt_id and h.org_id=t.org_id and h.remaining_bytes=0 where t.reservation_id=r.id)),0)
$$;



create or replace function tw_identity.workflow_attachment_ownership_guard() returns trigger
language plpgsql security definer set search_path='' as $$
declare v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;
 u tw_identity.workflow_submission_units%rowtype;w tw_identity.workflow_versions%rowtype;
 d tw_identity.attachment_destinations%rowtype;f jsonb;c jsonb;visibility jsonb;n bigint;
begin
 if tg_op<>'INSERT' then raise exception 'Workflow reservation immutable' using errcode='42501';end if;
 perform 1 from tw_identity.data_intake_gate where singleton and workflow_attachment_ownership_enabled for share;
 if not found then raise exception 'Workflow attachment ownership unavailable' using errcode='42501';end if;
 v:=tw_identity.workflow_visit_context(new.org_id,new.group_id,new.application_id,new.visit_id,'applicant');
 if v.version is distinct from new.version or tw_identity.actor() is distinct from new.applicant_id then raise exception 'Workflow attachment scope mismatch' using errcode='42501';end if;
 select * into s from tw_identity.workflow_step_instances where visit_id=v.id and id=new.step_instance_id and step_id=new.step_id for update;
 if not found then raise exception 'Workflow attachment step unavailable' using errcode='42501';end if;
 select * into u from tw_identity.workflow_submission_units where visit_id=v.id and step_instance_id=s.id and id=new.submission_id and form_id=new.form_id for update;
 if not found or u.state not in ('awaiting_submission','draft') or (u.kind='primary' and s.state<>'awaiting_submission') or (u.kind='additional' and s.state<>'in_review')
 then raise exception 'Workflow attachment unit unavailable' using errcode='42501';end if;
 if (v.revision,s.revision,u.revision) is distinct from (new.visit_revision,new.step_revision,new.submission_revision)
 then raise exception 'Workflow attachment revision conflict' using errcode='40001';end if;
 select * into w from tw_identity.workflow_versions where (org_id,group_id,version)=(v.org_id,v.group_id,v.version) and sealed_at is not null;
 if not found or w.attachment_destination_id is distinct from new.destination_id then raise exception 'Workflow attachment destination unavailable' using errcode='42501';end if;
 select e.value into f from tw_identity.workflow_forms t cross join lateral jsonb_array_elements(t.definition->'fields') e
 where (t.org_id,t.group_id,t.version,t.step_id,t.id,t.purpose)=(u.org_id,u.group_id,u.version,u.step_id,u.form_id,u.kind) and e.value->>'id'=new.field_id::text;
 if not found or f->>'type' is distinct from 'attachment' or not coalesce(f->'allowedMimeTypes' ? new.expected_mime,false)
 or (f->>'maxBytes' is not null and new.expected_bytes>(f->>'maxBytes')::bigint)
 then raise exception 'Workflow attachment field policy mismatch' using errcode='22023';end if;
 c:=tw_identity.workflow_unit_condition_context(u);
 if c is not null then
  visibility:=tw_identity.workflow_unit_visibility(u,u.answers,false);
  if not coalesce((visibility->'visibleFieldIds') ? new.field_id::text,false) then raise exception 'Workflow attachment field hidden' using errcode='42501';end if;
 end if;
 select * into d from tw_identity.attachment_destinations where (org_id,group_id,id)=(v.org_id,v.group_id,new.destination_id) for update;
 if not found or not tw_identity.runtime_destination_registered(new.destination_id)
 or not tw_identity.physical_binding_matches(new.destination_id,new.binding_mode,new.binding_fingerprint)
 then raise exception 'Workflow attachment binding unavailable' using errcode='42501';end if;
 if new.expires_at<=clock_timestamp() or new.expires_at>clock_timestamp()+interval '5 minutes' or new.created_at>clock_timestamp()
 then raise exception 'Workflow attachment expiry invalid' using errcode='22023';end if;
 -- All rows are active in this foundation. No expiry-based capacity release.
 select count(*) into n from tw_identity.workflow_attachment_reservations r where r.submission_id=u.id and r.field_id=new.field_id and not exists(select 1 from tw_identity.workflow_attachment_cancellations_v1 c where c.reservation_id=r.id) and not exists(select 1 from tw_identity.workflow_removal_terminals_v1 t join tw_identity.database_workflow_transfer_completion_v1 h on h.attempt_id=t.attempt_id and h.org_id=t.org_id and h.remaining_bytes=0 where t.reservation_id=r.id);
 if (f->>'maxFiles' is not null and n>=(f->>'maxFiles')::bigint)
 or tw_identity.destination_charged_bytes(d.id)+new.expected_bytes>d.quota_bytes
 then raise exception 'Workflow attachment capacity exceeded' using errcode='40001';end if;
 if exists(select 1 from tw_identity.attachment_reservations where object_id=new.object_id)
 or exists(select 1 from tw_identity.approval_output_reservations where object_id=new.object_id)
 then raise exception 'Workflow attachment object conflict' using errcode='40001';end if;
 return new;
end $$;


create or replace function tw_identity.storage_check_budget_v2(p_destination uuid,p_new_bytes bigint,p_new_count integer)
 returns void language plpgsql security definer set search_path='' as $f$
declare g tw_identity.storage_attempt_budget_v2%rowtype;
 d tw_identity.storage_destination_budget_v2%rowtype;
 q bigint; n bigint; total numeric; dn bigint; dt numeric; charged numeric; wn bigint; wt numeric; wdn bigint; wdt numeric;
begin
 perform tw_identity.storage_lock_budget_v2();
 if p_new_bytes is null or p_new_count is null or
  not ((p_new_count=0 and p_new_bytes=0) or (p_new_count=1 and p_new_bytes between 1 and 10485760)) then
  raise exception 'Invalid storage admission' using errcode='22023';
 end if;
 select * into strict g from tw_identity.storage_attempt_budget_v2 where singleton for update;
 select quota_bytes into strict q from tw_identity.attachment_destinations
 where id=p_destination and enabled and verified_at is not null;
 select * into strict d from tw_identity.storage_destination_budget_v2 where destination_id=p_destination for update;
 charged:=tw_identity.destination_charged_bytes(p_destination);
 if charged is null or charged<0 or charged>q then raise exception 'Storage capacity exceeded' using errcode='40001';end if;
 select count(*),coalesce(sum(expected_bytes),0) into n,total from tw_identity.storage_attempts_v2 where published_at is null and cleaned_at is null;
 select count(*),coalesce(sum(expected_bytes),0) into dn,dt from tw_identity.storage_attempts_v2 where destination_id=p_destination and published_at is null and cleaned_at is null;
 -- Only immutable publication plus settled bookkeeping hold ends D3 admission.
 select count(*),coalesce(sum(r.expected_bytes),0) into wn,wt
 from tw_identity.workflow_attachment_attempts_v1 a join tw_identity.workflow_attachment_reservations r on r.id=a.reservation_id
 where NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 p JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=p.attempt_id AND h.org_id=p.org_id WHERE p.attempt_id=a.attempt_id AND p.org_id=a.org_id AND h.remaining_bytes=0) AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_removal_terminals_v1 t JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=t.attempt_id AND h.org_id=t.org_id AND h.remaining_bytes=0 WHERE t.attempt_id=a.attempt_id AND t.org_id=a.org_id);
 select count(*),coalesce(sum(r.expected_bytes),0) into wdn,wdt
 from tw_identity.workflow_attachment_attempts_v1 a join tw_identity.workflow_attachment_reservations r on r.id=a.reservation_id
 where a.destination_id=p_destination AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 p JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=p.attempt_id AND h.org_id=p.org_id WHERE p.attempt_id=a.attempt_id AND p.org_id=a.org_id AND h.remaining_bytes=0) AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_removal_terminals_v1 t JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=t.attempt_id AND h.org_id=t.org_id AND h.remaining_bytes=0 WHERE t.attempt_id=a.attempt_id AND t.org_id=a.org_id);
 if n+wn+p_new_count>g.max_held_attempts or total+wt+p_new_bytes>g.max_held_bytes
 or dn+wdn+p_new_count>d.max_held_attempts or dt+wdt+p_new_bytes>d.max_held_bytes then
  raise exception 'Storage admission capacity exceeded' using errcode='40001';
 end if;
end $f$;



CREATE OR REPLACE FUNCTION tw_identity.workflow_reservation_page_v1(s jsonb,p_after uuid,p_limit integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE u tw_identity.workflow_submission_units%rowtype;r tw_identity.workflow_attachment_reservations%rowtype;n integer:=0;lim integer;items jsonb:='[]';last_id uuid;more boolean:=false;status text;
BEGIN
 lim:=tw_identity.workflow_page_limit(p_limit);u:=tw_identity.workflow_cancel_scope_v1(s);
 FOR r IN SELECT x.* FROM tw_identity.workflow_attachment_reservations x WHERE x.submission_id=u.id AND x.field_id=(s->>'fieldId')::uuid AND x.applicant_id=auth.uid() AND (p_after IS NULL OR x.id>p_after) ORDER BY x.id LIMIT lim+1 LOOP
  IF n=lim THEN more:=true;EXIT;END IF;
  status:=CASE WHEN EXISTS(SELECT 1 FROM tw_identity.workflow_removal_terminals_v1 t JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=t.attempt_id AND h.org_id=t.org_id AND h.remaining_bytes=0 WHERE t.reservation_id=r.id) THEN 'removed'
   WHEN EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 c WHERE c.reservation_id=r.id) THEN 'cancelled'
   WHEN EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 p WHERE p.reservation_id=r.id) THEN 'committed'
   WHEN NOT tw_identity.workflow_unclaimed_reservation_v1(r) THEN 'unconfirmed'
   WHEN r.expires_at<=clock_timestamp() THEN 'expired' ELSE 'reserved' END;
  items:=items||jsonb_build_array(jsonb_build_object('reservationId',r.id,'fieldId',r.field_id,'bytes',r.expected_bytes,'mime',r.expected_mime,'state',status,'canCancel',status IN ('expired','reserved')));
  last_id:=r.id;n:=n+1;
 END LOOP;
 RETURN jsonb_build_object('submissionId',u.id,'fieldId',(s->>'fieldId')::uuid,'submissionRevision',u.revision,'items',items,'nextAfter',CASE WHEN more THEN last_id ELSE NULL END);
END $f$;

REVOKE ALL ON FUNCTION tw_identity.workflow_removal_scope_v1(uuid),tw_identity.workflow_removal_approve_v1(uuid,boolean),
 tw_identity.workflow_removal_target_v1(uuid),tw_identity.workflow_removal_spend_v1(uuid,uuid,text),
 tw_identity.workflow_removal_terminal_v1(uuid,uuid,text,text,text),tw_identity.workflow_removal_settle_v1() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
COMMIT;
