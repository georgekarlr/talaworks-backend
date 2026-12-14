-- ROLLBACK-ONLY local catalog rehearsal, not a hosted migration or authority.
-- Never execute against hosted or tenant data. Requires the reviewed 81-table
-- closed candidate chain in the designated synthetic PostgreSQL 16 database.
-- No writers, signer, permit RPC, provider operations or activation.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='60s';
DO $local$
BEGIN
 IF current_database()<>'tw_d3_recovery_review' OR inet_server_addr() IS NOT NULL
 OR current_user<>'postgres' OR session_user<>'postgres'
 OR current_setting('server_version_num')::integer NOT BETWEEN 160000 AND 169999
 THEN RAISE EXCEPTION 'Dedicated disposable PostgreSQL 16 review database required';END IF;
END $local$;
LOCK TABLE tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1,
 tw_identity.storage_object_identity_v2,tw_identity.attachment_destinations,
 tw_identity.workflow_removal_approvals_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p'))<>81
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_conversation_serving_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_assignment_serving_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid='tw_identity.database_quota_scope_v1(text,jsonb)'::regprocedure AND NOT p.prosecdef AND md5(p.prosrc)='a47e32f392c4bb760269a42089460a88')
 OR NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid='tw_identity.account_database_quota_v1()'::regprocedure AND p.prosecdef AND md5(p.prosrc)='257bf287030f29095d75894c6feabd31')
 THEN RAISE EXCEPTION 'Exact closed writer-fence rehearsal prerequisites required';END IF;
END $guard$;
-- One scope for each global object registry ID. The provider key digest is a
-- placeholder for a trusted independent resolver, not an alias proof.
-- Bind the real tenant/group/destination and registry tuple without modifying
-- existing parent keys, fingerprints, reservations or registry history.
CREATE TABLE tw_identity.workflow_writer_fence_scopes_v1(
 object_id uuid PRIMARY KEY,org_id uuid NOT NULL,group_id uuid NOT NULL,destination_id uuid NOT NULL,
 reservation_kind text NOT NULL CHECK(reservation_kind IN ('applicant','output','workflow')),
 reservation_id uuid NOT NULL,slot_id uuid NOT NULL,
 binding_mode text NOT NULL CHECK(binding_mode IN ('byos','talaworks_managed')),
 binding_fingerprint text NOT NULL CHECK(binding_fingerprint~'^[a-f0-9]{64}$'),
 physical_key_digest text NOT NULL UNIQUE CHECK(physical_key_digest~'^[a-f0-9]{64}$'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(object_id,org_id),
 UNIQUE(object_id,org_id,reservation_kind,reservation_id,destination_id),
 FOREIGN KEY(object_id,reservation_kind,reservation_id,destination_id,slot_id)
  REFERENCES tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id,slot_id),
 FOREIGN KEY(org_id,group_id,destination_id)
  REFERENCES tw_identity.attachment_destinations(org_id,group_id,id)
);
-- D3 cleanup fence bound to one exact preexisting approved job. Scope may
-- record D2 writers, but this candidate does not introduce D2 cleanup authority.
CREATE TABLE tw_identity.workflow_writer_fences_v1(
 fence_id uuid PRIMARY KEY,object_id uuid NOT NULL UNIQUE,org_id uuid NOT NULL,
 reservation_kind text NOT NULL CHECK(reservation_kind='workflow'),
 reservation_id uuid NOT NULL,destination_id uuid NOT NULL,attempt_id uuid NOT NULL,
 job_id uuid NOT NULL UNIQUE,provider_id text NOT NULL CHECK(provider_id~'^[A-Za-z0-9._-]{1,512}$'),
 operator_id uuid NOT NULL,operator_session uuid NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(fence_id,object_id,org_id),
 FOREIGN KEY(object_id,org_id,reservation_kind,reservation_id,destination_id)
  REFERENCES tw_identity.workflow_writer_fence_scopes_v1(object_id,org_id,reservation_kind,reservation_id,destination_id),
 FOREIGN KEY(job_id,attempt_id,org_id,reservation_id,destination_id,provider_id)
  REFERENCES tw_identity.workflow_removal_approvals_v1(job_id,attempt_id,org_id,reservation_id,destination_id,provider_id),
 FOREIGN KEY(job_id,org_id,operator_id)
  REFERENCES tw_identity.workflow_removal_approvals_v1(job_id,org_id,operator_id)
);
-- Global operation identity shared by writer permits and cleanup spends.
-- No authorization, token issuance or provider effect follows from a row.
CREATE TABLE tw_identity.workflow_writer_fence_operations_v1(
 operation_id uuid PRIMARY KEY,object_id uuid NOT NULL,org_id uuid NOT NULL,
 operation_kind text NOT NULL CHECK(operation_kind IN ('writer','cleanup')),
 epoch integer NOT NULL CHECK(epoch IN (1,2)),
 operation_digest text NOT NULL CHECK(operation_digest~'^[a-f0-9]{64}$'),
 writer_role text,operation_class text,fence_id uuid,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK((operation_kind='writer' AND epoch=1 AND fence_id IS NULL
  AND writer_role IS NOT NULL AND writer_role IN ('d2-applicant','d2-output','d3-workflow','maintenance')
  AND operation_class IS NOT NULL AND operation_class IN ('upload-token','single-upload','multipart-start','multipart-part','multipart-finish','multipart-cancel','delete-version'))
 OR (operation_kind='cleanup' AND epoch=2 AND fence_id IS NOT NULL AND writer_role IS NULL AND operation_class IS NULL)),
 UNIQUE(operation_id,object_id,org_id,operation_kind,operation_digest),
 UNIQUE(operation_id,object_id,org_id,fence_id,operation_digest),
 FOREIGN KEY(object_id,org_id) REFERENCES tw_identity.workflow_writer_fence_scopes_v1(object_id,org_id),
 FOREIGN KEY(fence_id,object_id,org_id) REFERENCES tw_identity.workflow_writer_fences_v1(fence_id,object_id,org_id)
);
-- A single append-only journal. Evidence digests are unverified references.
-- Shape and relational constraints are NOT transition validity; a future
-- authority must serialize sequence/epoch and validate every referenced record.
CREATE TABLE tw_identity.workflow_writer_fence_events_v1(
 object_id uuid NOT NULL,org_id uuid NOT NULL,sequence bigint NOT NULL CHECK(sequence>0),
 epoch integer NOT NULL CHECK(epoch IN (1,2)),
 kind text NOT NULL CHECK(kind IN ('admit','dispatch','uncertain','conclude','never-dispatched','begin-fence','confirm-fenced','record-spend','record-terminal')),
 operation_id uuid,operation_kind text,operation_digest text,fence_id uuid,evidence_digest text,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(object_id,sequence),
 UNIQUE(operation_id,kind),UNIQUE(fence_id,kind),
 CHECK(operation_digest IS NULL OR operation_digest~'^[a-f0-9]{64}$'),
 CHECK(evidence_digest IS NULL OR evidence_digest~'^[a-f0-9]{64}$'),
 CHECK(
  (kind IN ('admit','dispatch','uncertain','conclude','never-dispatched')
   AND operation_id IS NOT NULL AND operation_kind IS NOT NULL AND operation_kind='writer'
   AND operation_digest IS NOT NULL AND fence_id IS NULL
   AND (kind NOT IN ('admit','dispatch') OR epoch=1)
   AND ((kind IN ('conclude','never-dispatched') AND evidence_digest IS NOT NULL)
    OR (kind IN ('admit','dispatch','uncertain') AND evidence_digest IS NULL)))
  OR (kind IN ('begin-fence','confirm-fenced') AND operation_id IS NULL AND operation_kind IS NULL
   AND operation_digest IS NULL AND fence_id IS NOT NULL
   AND ((kind='begin-fence' AND epoch=1 AND evidence_digest IS NULL)
    OR (kind='confirm-fenced' AND epoch=2 AND evidence_digest IS NOT NULL)))
  OR (kind IN ('record-spend','record-terminal') AND epoch=2
   AND operation_id IS NOT NULL AND operation_kind IS NOT NULL AND operation_kind='cleanup'
   AND operation_digest IS NOT NULL AND fence_id IS NOT NULL
   AND ((kind='record-spend' AND evidence_digest IS NULL) OR (kind='record-terminal' AND evidence_digest IS NOT NULL)))
 ),
 FOREIGN KEY(object_id,org_id) REFERENCES tw_identity.workflow_writer_fence_scopes_v1(object_id,org_id),
 FOREIGN KEY(fence_id,object_id,org_id) REFERENCES tw_identity.workflow_writer_fences_v1(fence_id,object_id,org_id),
 FOREIGN KEY(operation_id,object_id,org_id,operation_kind,operation_digest)
  REFERENCES tw_identity.workflow_writer_fence_operations_v1(operation_id,object_id,org_id,operation_kind,operation_digest),
 FOREIGN KEY(operation_id,object_id,org_id,fence_id,operation_digest)
  REFERENCES tw_identity.workflow_writer_fence_operations_v1(operation_id,object_id,org_id,fence_id,operation_digest)
);
-- Keep all four relations unconditionally closed, including to a trusted
-- server role. Existing review-only trigger raises on every attempted insert.
ALTER TABLE tw_identity.workflow_writer_fence_scopes_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_writer_fence_scopes_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER fencing_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_writer_fence_scopes_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER fencing_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_writer_fence_scopes_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER fencing_review_only_v1 BEFORE INSERT ON tw_identity.workflow_writer_fence_scopes_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_identity.workflow_writer_fences_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_writer_fences_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER fencing_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_writer_fences_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER fencing_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_writer_fences_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER fencing_review_only_v1 BEFORE INSERT ON tw_identity.workflow_writer_fences_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_identity.workflow_writer_fence_operations_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_writer_fence_operations_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER fencing_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_writer_fence_operations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER fencing_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_writer_fence_operations_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER fencing_review_only_v1 BEFORE INSERT ON tw_identity.workflow_writer_fence_operations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_identity.workflow_writer_fence_events_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_writer_fence_events_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER fencing_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_writer_fence_events_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER fencing_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_writer_fence_events_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER fencing_review_only_v1 BEFORE INSERT ON tw_identity.workflow_writer_fence_events_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
-- Exact latest 68-relation meter plus four direct org_id mappings. No new
-- completion reserve, physical capacity release or accounting enforcement.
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
 WHEN p_table IN ('workflow_writer_fence_scopes_v1','workflow_writer_fences_v1','workflow_writer_fence_operations_v1','workflow_writer_fence_events_v1') THEN o:=(p_row->>'org_id')::uuid;
 WHEN p_table IN ('workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_owner_deletions','workflow_recovery_jobs_v1','workflow_recovery_renewals_v1','workflow_recovery_rechecks_v1','workflow_recovery_recheck_opens_v1','workflow_removal_evidence_v1','workflow_attachment_retirements_v1','workflow_unspent_retirements_v1','workflow_recovery_opens_v1','workflow_recovery_evidence_v1','workflow_removal_approvals_v1','workflow_removal_spends_v1','workflow_removal_terminals_v1','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') THEN o:=(p_row->>'org_id')::uuid;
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
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_generation_identity_v1','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_writer_fence_scopes_v1','workflow_writer_fences_v1','workflow_writer_fence_operations_v1','workflow_writer_fence_events_v1','workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_optional_closures','workflow_owner_deletions','workflow_recovery_jobs_v1','workflow_recovery_renewals_v1','workflow_recovery_rechecks_v1','workflow_recovery_recheck_opens_v1','workflow_removal_evidence_v1','workflow_attachment_retirements_v1','workflow_unspent_retirements_v1','workflow_recovery_opens_v1','workflow_recovery_evidence_v1','workflow_removal_approvals_v1','workflow_removal_spends_v1','workflow_removal_terminals_v1','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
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
END $function$;
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_writer_fence_scopes_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_writer_fence_scopes_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_writer_fences_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_writer_fences_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_writer_fence_operations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_writer_fence_operations_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_writer_fence_events_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_writer_fence_events_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
DO $review$
DECLARE t text;rel oid;
BEGIN
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p'))<>85
 THEN RAISE EXCEPTION 'Unexpected rehearsal catalog count';END IF;
 FOREACH t IN ARRAY ARRAY['workflow_writer_fence_scopes_v1','workflow_writer_fences_v1','workflow_writer_fence_operations_v1','workflow_writer_fence_events_v1'] LOOP
  rel:=to_regclass('tw_identity.'||t);
  IF rel IS NULL OR NOT EXISTS(SELECT 1 FROM pg_class c WHERE c.oid=rel AND c.relrowsecurity)
  OR (SELECT count(*) FROM pg_trigger g WHERE g.tgrelid=rel AND NOT g.tgisinternal AND g.tgenabled IN ('O','A') AND g.tgname IN ('fencing_immutable_v1','fencing_no_truncate_v1','fencing_review_only_v1','zz_database_quota_v1','zz_database_quota_no_truncate_v1'))<>5
  OR EXISTS(SELECT 1 FROM pg_class c CROSS JOIN LATERAL aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a WHERE c.oid=rel AND a.grantee=0)
  THEN RAISE EXCEPTION 'Unexpected rehearsal relation: %',t;END IF;
 END LOOP;
END $review$;
-- Phase 9 extension. All preceding Phase 3 statements are preserved in
-- this same transaction. Shared namespace overhead is NOT assigned to a
-- tenant quota yet. The separate review schema must never be installed.
DO $namespace_guard$
BEGIN
 IF to_regnamespace('tw_fencing_lineage_review') IS NOT NULL
 THEN RAISE EXCEPTION 'Lineage review schema must be absent';END IF;
END $namespace_guard$;
CREATE SCHEMA tw_fencing_lineage_review;
REVOKE ALL ON SCHEMA tw_fencing_lineage_review FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
-- Exact additional FK keys on the rollback-only Phase 3 relations.
ALTER TABLE tw_identity.workflow_writer_fence_scopes_v1
 ADD UNIQUE(object_id,org_id,group_id,destination_id,physical_key_digest);
ALTER TABLE tw_identity.workflow_writer_fence_operations_v1
 ADD UNIQUE(operation_id,object_id,org_id,operation_kind,operation_digest,operation_class);
-- Conservative provider account/bucket equivalence domain, not a prefix,
-- tenant, credential role or key generation. Digest provenance is external.
CREATE TABLE tw_fencing_lineage_review.namespaces(
 namespace_digest text PRIMARY KEY CHECK(namespace_digest~'^[a-f0-9]{64}$'),
 resolver_evidence_digest text NOT NULL CHECK(resolver_evidence_digest~'^[a-f0-9]{64}$')
);
CREATE TABLE tw_fencing_lineage_review.destinations(
 destination_id uuid PRIMARY KEY,namespace_digest text NOT NULL REFERENCES tw_fencing_lineage_review.namespaces(namespace_digest),
 org_id uuid NOT NULL,group_id uuid NOT NULL,
 UNIQUE(namespace_digest,destination_id,org_id,group_id),
 FOREIGN KEY(org_id,group_id,destination_id)
  REFERENCES tw_identity.attachment_destinations(org_id,group_id,id)
);
CREATE TABLE tw_fencing_lineage_review.objects(
 object_id uuid PRIMARY KEY,namespace_digest text NOT NULL,org_id uuid NOT NULL,group_id uuid NOT NULL,
 destination_id uuid NOT NULL,physical_key_digest text NOT NULL UNIQUE CHECK(physical_key_digest~'^[a-f0-9]{64}$'),
 UNIQUE(namespace_digest,object_id),UNIQUE(namespace_digest,object_id,org_id),
 FOREIGN KEY(namespace_digest,destination_id,org_id,group_id)
  REFERENCES tw_fencing_lineage_review.destinations(namespace_digest,destination_id,org_id,group_id),
 FOREIGN KEY(object_id,org_id,group_id,destination_id,physical_key_digest)
  REFERENCES tw_identity.workflow_writer_fence_scopes_v1(object_id,org_id,group_id,destination_id,physical_key_digest)
);
-- Logical multipart session reference, not provider file ID. Future authority
-- must resolve actual canonical session and independently verified provider ID.
CREATE TABLE tw_fencing_lineage_review.sessions(
 session_digest text PRIMARY KEY CHECK(session_digest~'^[a-f0-9]{64}$'),
 namespace_digest text NOT NULL,object_id uuid NOT NULL,org_id uuid NOT NULL,
 UNIQUE(session_digest,namespace_digest,object_id,org_id),
 FOREIGN KEY(namespace_digest,object_id,org_id) REFERENCES tw_fencing_lineage_review.objects(namespace_digest,object_id,org_id)
);
-- One ID domain for roots and descendants, global across namespaces.
-- Root role and namespace are pinned throughout the entire lineage.
CREATE TABLE tw_fencing_lineage_review.nodes(
 record_id uuid PRIMARY KEY,namespace_digest text NOT NULL REFERENCES tw_fencing_lineage_review.namespaces(namespace_digest),
 root_id uuid NOT NULL,node_kind text NOT NULL CHECK(node_kind IN ('key','account','bucket-upload','part-upload','writer')),
 credential_role text NOT NULL CHECK(credential_role IN ('transfer','multipart-transfer','inspection','cleanup','multipart-cleanup')),
 parent_id uuid,parent_kind text,operation text,request_digest text,
 object_id uuid,org_id uuid,session_digest text,
 root_kind text GENERATED ALWAYS AS ('key'::text) STORED,
 parent_session_digest text GENERATED ALWAYS AS (CASE WHEN operation='b2_upload_part' THEN session_digest END) STORED,
 object_operation_kind text GENERATED ALWAYS AS (CASE WHEN node_kind IN ('part-upload','writer') THEN 'writer'::text END) STORED,
 object_operation_class text GENERATED ALWAYS AS (CASE operation
  WHEN 'b2_get_upload_part_url' THEN 'upload-token'
  WHEN 'b2_upload_file' THEN 'single-upload'
  WHEN 'b2_start_large_file' THEN 'multipart-start'
  WHEN 'b2_upload_part' THEN 'multipart-part'
  WHEN 'b2_finish_large_file' THEN 'multipart-finish'
  WHEN 'b2_cancel_large_file' THEN 'multipart-cancel'
  WHEN 'b2_delete_file_version' THEN 'delete-version' END) STORED,
 UNIQUE(record_id,namespace_digest,node_kind),
 UNIQUE(record_id,namespace_digest,credential_role,node_kind),
 UNIQUE(record_id,namespace_digest,root_id,credential_role,node_kind),
 UNIQUE(record_id,namespace_digest,object_id,org_id,session_digest),
 UNIQUE(record_id,namespace_digest,node_kind,request_digest),
 CHECK(parent_id IS NULL OR parent_id<>record_id),
 CHECK(request_digest IS NULL OR request_digest~'^[a-f0-9]{64}$'),
 CHECK(
  (node_kind='key' AND root_id=record_id AND parent_id IS NULL AND parent_kind IS NULL AND operation IS NULL AND request_digest IS NULL AND object_id IS NULL AND org_id IS NULL AND session_digest IS NULL)
  OR (node_kind<>'key' AND root_id<>record_id AND parent_id IS NOT NULL AND parent_kind IS NOT NULL AND operation IS NOT NULL AND request_digest IS NOT NULL
   AND (
    (node_kind='account' AND parent_kind='key' AND parent_id=root_id AND operation='b2_authorize_account' AND object_id IS NULL AND org_id IS NULL AND session_digest IS NULL)
    OR (node_kind='bucket-upload' AND parent_kind='account' AND credential_role='transfer' AND operation='b2_get_upload_url' AND object_id IS NULL AND org_id IS NULL AND session_digest IS NULL)
    OR (node_kind='part-upload' AND parent_kind='account' AND credential_role='multipart-transfer' AND operation='b2_get_upload_part_url' AND object_id IS NOT NULL AND org_id IS NOT NULL AND session_digest IS NOT NULL)
    OR (node_kind='writer' AND object_id IS NOT NULL AND org_id IS NOT NULL AND (
     (operation='b2_upload_file' AND credential_role='transfer' AND parent_kind='bucket-upload' AND session_digest IS NULL)
     OR (operation='b2_start_large_file' AND credential_role='multipart-transfer' AND parent_kind='account' AND session_digest IS NOT NULL)
     OR (operation='b2_upload_part' AND credential_role='multipart-transfer' AND parent_kind='part-upload' AND session_digest IS NOT NULL)
     OR (operation='b2_finish_large_file' AND credential_role='multipart-transfer' AND parent_kind='account' AND session_digest IS NOT NULL)
     OR (operation='b2_cancel_large_file' AND credential_role='multipart-cleanup' AND parent_kind='account' AND session_digest IS NOT NULL)
     OR (operation='b2_delete_file_version' AND credential_role IN ('cleanup','multipart-cleanup') AND parent_kind='account' AND session_digest IS NULL)
    ))
   )
  )
 ),
 FOREIGN KEY(root_id,namespace_digest,credential_role,root_kind)
  REFERENCES tw_fencing_lineage_review.nodes(record_id,namespace_digest,credential_role,node_kind),
 FOREIGN KEY(parent_id,namespace_digest,root_id,credential_role,parent_kind)
  REFERENCES tw_fencing_lineage_review.nodes(record_id,namespace_digest,root_id,credential_role,node_kind),
 FOREIGN KEY(namespace_digest,object_id,org_id)
  REFERENCES tw_fencing_lineage_review.objects(namespace_digest,object_id,org_id),
 FOREIGN KEY(session_digest,namespace_digest,object_id,org_id)
  REFERENCES tw_fencing_lineage_review.sessions(session_digest,namespace_digest,object_id,org_id),
 -- MATCH SIMPLE deliberately skips this only for non-part descendants.
 FOREIGN KEY(parent_id,namespace_digest,object_id,org_id,parent_session_digest)
  REFERENCES tw_fencing_lineage_review.nodes(record_id,namespace_digest,object_id,org_id,session_digest),
 -- Part-token and object writer share exact ID/digest/class with the object
 -- journal. Namespace-only account/bucket issuance has no fabricated object.
 FOREIGN KEY(record_id,object_id,org_id,object_operation_kind,request_digest,object_operation_class)
  REFERENCES tw_identity.workflow_writer_fence_operations_v1(operation_id,object_id,org_id,operation_kind,operation_digest,operation_class)
);
-- One append-only event history per namespace. No materialized state can
-- substitute for full replay. Evidence digests are only reference shapes.
CREATE TABLE tw_fencing_lineage_review.events(
 namespace_digest text NOT NULL REFERENCES tw_fencing_lineage_review.namespaces(namespace_digest),
 sequence bigint NOT NULL CHECK(sequence>0),epoch integer NOT NULL CHECK(epoch IN (1,2)),
 kind text NOT NULL CHECK(kind IN ('register-key','retire-key','begin-barrier','admit','dispatch','uncertain','issued','never-dispatched','close')),
 record_id uuid,record_kind text,request_digest text,barrier_id uuid,
 outcome_digest text,drain_digest text,unusable_digest text,inventory_digest text,revocation_digest text,exclusion_digest text,
 PRIMARY KEY(namespace_digest,sequence),UNIQUE(record_id,kind),UNIQUE(barrier_id),
 CHECK(request_digest IS NULL OR request_digest~'^[a-f0-9]{64}$'),
 CHECK(outcome_digest IS NULL OR outcome_digest~'^[a-f0-9]{64}$'),
 CHECK(drain_digest IS NULL OR drain_digest~'^[a-f0-9]{64}$'),
 CHECK(unusable_digest IS NULL OR unusable_digest~'^[a-f0-9]{64}$'),
 CHECK(inventory_digest IS NULL OR inventory_digest~'^[a-f0-9]{64}$'),
 CHECK(revocation_digest IS NULL OR revocation_digest~'^[a-f0-9]{64}$'),
 CHECK(exclusion_digest IS NULL OR exclusion_digest~'^[a-f0-9]{64}$'),
 CHECK(
  (kind='begin-barrier' AND epoch=1 AND barrier_id IS NOT NULL AND record_id IS NULL AND record_kind IS NULL AND request_digest IS NULL
   AND outcome_digest IS NULL AND drain_digest IS NULL AND unusable_digest IS NULL AND inventory_digest IS NULL AND revocation_digest IS NULL AND exclusion_digest IS NULL)
  OR (kind IN ('register-key','retire-key') AND barrier_id IS NULL AND record_id IS NOT NULL AND record_kind IS NOT NULL AND record_kind='key' AND request_digest IS NULL
   AND drain_digest IS NULL AND unusable_digest IS NULL AND inventory_digest IS NULL AND revocation_digest IS NULL AND exclusion_digest IS NULL
   AND ((kind='register-key' AND epoch=1 AND outcome_digest IS NULL) OR (kind='retire-key' AND outcome_digest IS NOT NULL)))
  OR (kind IN ('admit','dispatch','uncertain','issued','never-dispatched','close') AND barrier_id IS NULL AND record_id IS NOT NULL
   AND record_kind IS NOT NULL AND record_kind IN ('account','bucket-upload','part-upload','writer') AND request_digest IS NOT NULL
   AND (
    (kind IN ('admit','dispatch','uncertain') AND (kind='uncertain' OR epoch=1) AND outcome_digest IS NULL AND drain_digest IS NULL AND unusable_digest IS NULL AND inventory_digest IS NULL AND revocation_digest IS NULL AND exclusion_digest IS NULL)
    OR (kind='issued' AND record_kind<>'writer' AND outcome_digest IS NOT NULL AND drain_digest IS NULL AND unusable_digest IS NULL AND inventory_digest IS NULL AND revocation_digest IS NULL AND exclusion_digest IS NULL)
    OR (kind='never-dispatched' AND outcome_digest IS NULL AND drain_digest IS NULL AND unusable_digest IS NULL AND inventory_digest IS NULL AND revocation_digest IS NOT NULL AND exclusion_digest IS NOT NULL)
    OR (kind='close' AND outcome_digest IS NOT NULL AND drain_digest IS NOT NULL AND revocation_digest IS NULL AND exclusion_digest IS NULL
     AND ((record_kind='writer' AND unusable_digest IS NULL AND inventory_digest IS NULL) OR (record_kind<>'writer' AND unusable_digest IS NOT NULL AND inventory_digest IS NOT NULL)))
   )
  )
 ),
 FOREIGN KEY(record_id,namespace_digest,record_kind) REFERENCES tw_fencing_lineage_review.nodes(record_id,namespace_digest,node_kind),
 FOREIGN KEY(record_id,namespace_digest,record_kind,request_digest) REFERENCES tw_fencing_lineage_review.nodes(record_id,namespace_digest,node_kind,request_digest)
);
CREATE UNIQUE INDEX lineage_one_barrier ON tw_fencing_lineage_review.events(namespace_digest) WHERE kind='begin-barrier';
-- All review tables remain non-writable, including to the fixture owner.
-- No shared credential overhead is allocated to an arbitrary organization.
ALTER TABLE tw_fencing_lineage_review.namespaces ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_fencing_lineage_review.namespaces FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER lineage_immutable BEFORE UPDATE OR DELETE ON tw_fencing_lineage_review.namespaces FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_no_truncate BEFORE TRUNCATE ON tw_fencing_lineage_review.namespaces FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_review_only BEFORE INSERT ON tw_fencing_lineage_review.namespaces FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_fencing_lineage_review.destinations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_fencing_lineage_review.destinations FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER lineage_immutable BEFORE UPDATE OR DELETE ON tw_fencing_lineage_review.destinations FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_no_truncate BEFORE TRUNCATE ON tw_fencing_lineage_review.destinations FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_review_only BEFORE INSERT ON tw_fencing_lineage_review.destinations FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_fencing_lineage_review.objects ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_fencing_lineage_review.objects FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER lineage_immutable BEFORE UPDATE OR DELETE ON tw_fencing_lineage_review.objects FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_no_truncate BEFORE TRUNCATE ON tw_fencing_lineage_review.objects FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_review_only BEFORE INSERT ON tw_fencing_lineage_review.objects FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_fencing_lineage_review.sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_fencing_lineage_review.sessions FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER lineage_immutable BEFORE UPDATE OR DELETE ON tw_fencing_lineage_review.sessions FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_no_truncate BEFORE TRUNCATE ON tw_fencing_lineage_review.sessions FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_review_only BEFORE INSERT ON tw_fencing_lineage_review.sessions FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_fencing_lineage_review.nodes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_fencing_lineage_review.nodes FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER lineage_immutable BEFORE UPDATE OR DELETE ON tw_fencing_lineage_review.nodes FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_no_truncate BEFORE TRUNCATE ON tw_fencing_lineage_review.nodes FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_review_only BEFORE INSERT ON tw_fencing_lineage_review.nodes FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
ALTER TABLE tw_fencing_lineage_review.events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_fencing_lineage_review.events FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER lineage_immutable BEFORE UPDATE OR DELETE ON tw_fencing_lineage_review.events FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_no_truncate BEFORE TRUNCATE ON tw_fencing_lineage_review.events FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER lineage_review_only BEFORE INSERT ON tw_fencing_lineage_review.events FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
DO $lineage_review$
DECLARE t text;rel oid;
BEGIN
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p'))<>85
 OR (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_fencing_lineage_review' AND c.relkind IN ('r','p'))<>6
 THEN RAISE EXCEPTION 'Unexpected combined rehearsal catalog count';END IF;
 FOREACH t IN ARRAY ARRAY['namespaces','destinations','objects','sessions','nodes','events'] LOOP
  rel:=to_regclass('tw_fencing_lineage_review.'||t);
  IF rel IS NULL OR NOT EXISTS(SELECT 1 FROM pg_class c WHERE c.oid=rel AND c.relrowsecurity)
   OR (SELECT count(*) FROM pg_trigger g WHERE g.tgrelid=rel AND NOT g.tgisinternal AND g.tgenabled IN ('O','A') AND g.tgname IN ('lineage_immutable','lineage_no_truncate','lineage_review_only'))<>3
   OR EXISTS(SELECT 1 FROM pg_class c CROSS JOIN LATERAL aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a WHERE c.oid=rel AND a.grantee<>c.relowner)
   OR EXISTS(SELECT 1 FROM pg_policy p WHERE p.polrelid=rel)
  THEN RAISE EXCEPTION 'Unexpected lineage relation: %',t;END IF;
 END LOOP;
END $lineage_review$;
-- One transaction includes both foundations. No object or function persists.
ROLLBACK;
