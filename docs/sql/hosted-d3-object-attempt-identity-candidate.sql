-- Source-only D3 object registry and attempt identity candidate.
-- No live migration, caller grants, dispatch, provider calls or activation.
-- Requires the D3-aware meter and both completion-reserve candidates.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL timezone='UTC';
SET LOCAL datestyle='ISO, YMD';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.attachment_reservations,
 tw_identity.approval_output_reservations,tw_identity.workflow_attachment_reservations,
 tw_identity.workflow_attachment_reservation_receipts,tw_identity.storage_object_identity_v2,
 tw_identity.storage_attempts_v2,tw_identity.storage_dispatch_v2,
 tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $registry_preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR (SELECT array_agg(c.relname::text ORDER BY c.relname COLLATE "C") FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p')) IS DISTINCT FROM ARRAY['approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','challenge_config','challenges','committed_attachments','data_case_events','data_case_workflow','data_intake_gate','data_submissions','database_attempt_completion_v1','database_case_completion_v1','database_workflow_unit_completion_v1','database_workflow_visit_completion_v1','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','identities','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organization_database_quota_v1','organizations','principals','storage_attempt_budget_v2','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_retained_capacity_v2','workflow_admissions','workflow_applications','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits']
 OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p') AND (c.relowner<>'postgres'::regrole OR NOT c.relrowsecurity OR c.relforcerowsecurity OR c.relkind<>'r'))
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.storage_object_identity_v2'::regclass AND conname='storage_object_identity_v2_reservation_kind_check' AND contype='c' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='tw_identity.storage_object_identity_v2'::regclass AND tgname='storage_registry_immutable_v2' AND tgenabled='O' AND NOT tgisinternal)
 OR NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='tw_identity.storage_object_identity_v2'::regclass AND tgname='zz_database_quota_v1' AND tgenabled='O' AND tgfoid=to_regprocedure('tw_identity.account_database_quota_v1()'))
 OR EXISTS(SELECT 1 FROM tw_identity.storage_object_identity_v2 WHERE reservation_kind NOT IN ('applicant','output'))
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_reservations w JOIN tw_identity.storage_object_identity_v2 i ON i.object_id=w.object_id)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_reservations w JOIN tw_identity.attachment_reservations a ON a.object_id=w.object_id)
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_reservations w JOIN tw_identity.approval_output_reservations o ON o.object_id=w.object_id)
 THEN RAISE EXCEPTION 'Inactive compatible registry and accounting required';END IF;
 -- Reject missing or inconsistent D2 identities; do not rewrite old history.
 IF EXISTS(SELECT 1 FROM tw_identity.attachment_reservations a WHERE NOT EXISTS(
  SELECT 1 FROM tw_identity.storage_object_identity_v2 i WHERE (i.object_id,i.reservation_kind,i.reservation_id,i.destination_id,i.slot_id)=(a.object_id,'applicant',a.id,a.destination_id,a.slot_id)))
 OR EXISTS(SELECT 1 FROM tw_identity.approval_output_reservations o WHERE NOT EXISTS(
  SELECT 1 FROM tw_identity.storage_object_identity_v2 i WHERE (i.object_id,i.reservation_kind,i.reservation_id,i.destination_id,i.slot_id)=(o.object_id,'output',o.id,o.destination_id,o.slot_id)))
 THEN RAISE EXCEPTION 'Existing D2 object registry incomplete';END IF;
END $registry_preflight$;

-- slot_id is the existing registry key column; its meaning is scoped by
-- reservation_kind. For workflow it stores the real D3 field UUID, not
-- a synthetic D2 attachment slot. Existing D2 generated keys stay unchanged.
ALTER TABLE tw_identity.storage_object_identity_v2
 DROP CONSTRAINT storage_object_identity_v2_reservation_kind_check,
 ADD CONSTRAINT storage_object_identity_v2_reservation_kind_check CHECK(reservation_kind IN ('applicant','output','workflow'));
-- Existing registry PK supplies cross-domain object uniqueness. The registry
-- remains immutable, including historical unclaimed or expired reservations.
INSERT INTO tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id,slot_id)
 SELECT object_id,'workflow',id,destination_id,field_id FROM tw_identity.workflow_attachment_reservations;

-- Narrow trigger under the existing table owner's authority. No change to
-- D2's restricted registry role or its existing insert-only function/ACL.
CREATE FUNCTION tw_identity.storage_register_workflow_object_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $register$
BEGIN
 IF TG_RELID<>'tw_identity.workflow_attachment_reservations'::regclass OR TG_LEVEL<>'ROW'
 OR TG_WHEN<>'AFTER' OR TG_OP<>'INSERT' OR current_user<>'postgres'
 THEN RAISE EXCEPTION 'Workflow registry context denied' USING errcode='42501';END IF;
 INSERT INTO tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id,slot_id)
 VALUES(NEW.object_id,'workflow',NEW.id,NEW.destination_id,NEW.field_id);
 RETURN NULL;
END $register$;
REVOKE ALL ON FUNCTION tw_identity.storage_register_workflow_object_v1() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER storage_workflow_object_insert_v1 AFTER INSERT ON tw_identity.workflow_attachment_reservations FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_register_workflow_object_v1();

-- Attempt identity only. There is deliberately no dispatch state, provider
-- identifier, observation, publication, or claim-authorizing RPC in this step.
-- One immutable attempt identity per actual reservation, with no synthetic D2
-- submission. A future claim transaction must authenticate/revalidate scope,
-- admission, revisions, sealed visibility, receipt and expiry before insertion.
ALTER TABLE tw_identity.workflow_attachment_reservations
 ADD CONSTRAINT workflow_attachment_attempt_binding_v1 UNIQUE
 (id,org_id,applicant_id,object_id,destination_id,field_id);
CREATE TABLE tw_identity.workflow_attachment_attempts_v1(
 attempt_id uuid PRIMARY KEY,
 reservation_id uuid NOT NULL UNIQUE,
 reservation_kind text GENERATED ALWAYS AS ('workflow'::text) STORED,
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 actor_id uuid NOT NULL REFERENCES tw_identity.principals(id),
 session_id uuid NOT NULL,
 object_id uuid NOT NULL UNIQUE,
 destination_id uuid NOT NULL,
 field_id uuid NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(reservation_id,org_id,actor_id,object_id,destination_id,field_id)
 REFERENCES tw_identity.workflow_attachment_reservations(id,org_id,applicant_id,object_id,destination_id,field_id),
 FOREIGN KEY(object_id,reservation_kind,reservation_id,destination_id,field_id)
 REFERENCES tw_identity.storage_object_identity_v2(object_id,reservation_kind,reservation_id,destination_id,slot_id),
 FOREIGN KEY(reservation_id) REFERENCES tw_identity.workflow_attachment_reservation_receipts(reservation_id)
);
ALTER TABLE tw_identity.workflow_attachment_attempts_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_attachment_attempts_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER workflow_attachment_attempt_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_attachment_attempts_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER workflow_attachment_attempt_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_attachment_attempts_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();

-- Extend existing logical accounting without changing reserve logic. The
-- new table is empty; registry backfill above uses the original registry meter.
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
 WHEN p_table IN ('workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') THEN o:=(p_row->>'org_id')::uuid;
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
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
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


CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_attachment_attempts_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_attachment_attempts_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
DO $registry_postcondition$
BEGIN
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_reservations w WHERE NOT EXISTS(
  SELECT 1 FROM tw_identity.storage_object_identity_v2 i WHERE (i.object_id,i.reservation_kind,i.reservation_id,i.destination_id,i.slot_id)=(w.object_id,'workflow',w.id,w.destination_id,w.field_id)))
 OR EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_attempts_v1)
 THEN RAISE EXCEPTION 'Workflow registry incomplete or attempt ledger not empty';END IF;
END $registry_postcondition$;
COMMIT;
