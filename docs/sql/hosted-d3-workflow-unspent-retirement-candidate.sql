-- Inactive candidate. No provider operation or historical content purge.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.workflow_attachment_attempts_v1,
 tw_identity.workflow_attachment_dispatch_v1,tw_identity.workflow_multipart_dispatch_v1,
 tw_identity.workflow_attachment_retirements_v1,tw_identity.organization_database_quota_v1 IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p'))<>80
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.data_intake_gate'::regclass AND conname='workflow_attachment_retirement_review_only_v1' AND convalidated)
 OR NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='tw_identity.organization_database_quota_v1'::regclass AND conname='quota_full_lifecycle_pending_v1' AND convalidated)
 THEN RAISE EXCEPTION 'Inactive unspent retirement prerequisites required';END IF;
END $guard$;
CREATE TABLE tw_identity.workflow_unspent_retirements_v1(
 attempt_id uuid PRIMARY KEY,org_id uuid NOT NULL,reservation_id uuid NOT NULL UNIQUE,destination_id uuid NOT NULL,
 actor_id uuid NOT NULL REFERENCES tw_identity.principals(id),session_id uuid NOT NULL,
 visit_revision integer NOT NULL CHECK(visit_revision>0),step_revision integer NOT NULL CHECK(step_revision>0),
 submission_revision integer NOT NULL CHECK(submission_revision>0),retired_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(attempt_id,org_id,reservation_id,destination_id) REFERENCES tw_identity.workflow_attachment_attempts_v1(attempt_id,org_id,reservation_id,destination_id)
);
ALTER TABLE tw_identity.workflow_unspent_retirements_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.workflow_unspent_retirements_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE TRIGGER unspent_immutable_v1 BEFORE UPDATE OR DELETE ON tw_identity.workflow_unspent_retirements_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER unspent_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_unspent_retirements_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.storage_deny_history_change_v2();
CREATE TRIGGER unspent_review_only_v1 BEFORE INSERT ON tw_identity.workflow_unspent_retirements_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.deny_workflow_dispatch_record_v1();
-- This predicate is meaningful only for the canonical spend-before-write
-- path. Never use it for any legacy/out-of-band provider write.
CREATE FUNCTION tw_identity.workflow_attempt_unspent_v1(r tw_identity.workflow_attachment_reservations,a tw_identity.workflow_attachment_attempts_v1)
RETURNS boolean LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path='' AS $f$
 SELECT coalesce(a.reservation_id=r.id AND a.org_id=r.org_id AND a.object_id=r.object_id AND a.destination_id=r.destination_id AND a.actor_id=r.applicant_id
 AND EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_reservation_receipts WHERE reservation_id=r.id)
 AND EXISTS(SELECT 1 FROM tw_identity.storage_object_identity_v2 i WHERE i.object_id=r.object_id AND i.reservation_kind='workflow' AND i.reservation_id=r.id AND i.destination_id=r.destination_id AND i.slot_id=r.field_id)
 AND EXISTS(SELECT 1 FROM tw_identity.database_workflow_transfer_completion_v1 h WHERE h.attempt_id=a.attempt_id AND h.org_id=a.org_id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_dispatch_v1 WHERE attempt_id=a.attempt_id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_dispatch_v1 WHERE attempt_id=a.attempt_id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_observations_v1 WHERE attempt_id=a.attempt_id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_multipart_observations_v1 WHERE attempt_id=a.attempt_id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.storage_generation_identity_v1 WHERE workflow_attempt_id=a.attempt_id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 WHERE reservation_id=r.id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_recovery_jobs_v1 WHERE attempt_id=a.attempt_id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 WHERE reservation_id=r.id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_retirements_v1 WHERE reservation_id=r.id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 WHERE object_id=r.object_id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.multipart_upload_sessions WHERE object_id=r.object_id),false)
$f$;
CREATE FUNCTION tw_identity.workflow_unspent_freeze_guard_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 PERFORM tw_identity.storage_lock_budget_v2();
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_unspent_retirements_v1 WHERE attempt_id=NEW.attempt_id)
 THEN RAISE EXCEPTION 'Retired unspent attempt' USING errcode='40001';END IF;
 RETURN NEW;
END $f$;
CREATE TRIGGER workflow_unspent_freeze_v1 BEFORE INSERT ON tw_identity.workflow_attachment_dispatch_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_unspent_freeze_guard_v1();
CREATE TRIGGER workflow_unspent_freeze_v1 BEFORE INSERT ON tw_identity.workflow_attachment_observations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_unspent_freeze_guard_v1();
CREATE TRIGGER workflow_unspent_freeze_v1 BEFORE INSERT ON tw_identity.workflow_multipart_dispatch_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_unspent_freeze_guard_v1();
CREATE TRIGGER workflow_unspent_freeze_v1 BEFORE INSERT ON tw_identity.workflow_multipart_observations_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_unspent_freeze_guard_v1();
CREATE TRIGGER workflow_unspent_freeze_v1 BEFORE INSERT ON tw_identity.workflow_attachment_publications_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.workflow_unspent_freeze_guard_v1();
CREATE FUNCTION tw_identity.workflow_retirement_owner_v1(p_org uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF tw_attachment_http_private.user_storage_context_ok() IS DISTINCT FROM true OR tw_identity.actor() IS DISTINCT FROM auth.uid()
 OR NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND workflow_attachment_retirement_enabled)
 THEN RAISE EXCEPTION 'Retirement unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id JOIN tw_identity.principals p ON p.id=o.owner_id
 WHERE o.id=p_org AND o.status='active' AND o.owner_id=auth.uid() AND m.status='active' AND p.state='active' FOR SHARE OF o,m,p;
 IF NOT FOUND THEN RAISE EXCEPTION 'Owner required' USING errcode='42501';END IF;
END $f$;
CREATE FUNCTION tw_identity.workflow_retire_unspent_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE r tw_identity.workflow_attachment_reservations%rowtype;a tw_identity.workflow_attachment_attempts_v1%rowtype;
 v tw_identity.workflow_visits%rowtype;s tw_identity.workflow_step_instances%rowtype;u tw_identity.workflow_submission_units%rowtype;held bigint;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['organizationId','reservationId','confirm']),false) OR q->'confirm' IS DISTINCT FROM 'true'::jsonb
 THEN RAISE EXCEPTION 'Confirmation required';END IF;
 PERFORM tw_identity.storage_lock_budget_v2();
 PERFORM tw_identity.workflow_retirement_owner_v1((q->>'organizationId')::uuid);
 SELECT * INTO STRICT r FROM tw_identity.workflow_attachment_reservations WHERE id=(q->>'reservationId')::uuid AND org_id=(q->>'organizationId')::uuid;
 SELECT * INTO STRICT v FROM tw_identity.workflow_visits WHERE id=r.visit_id AND org_id=r.org_id AND application_id=r.application_id AND group_id=r.group_id FOR UPDATE;
 SELECT * INTO STRICT s FROM tw_identity.workflow_step_instances WHERE id=r.step_instance_id AND visit_id=v.id FOR UPDATE;
 SELECT * INTO STRICT u FROM tw_identity.workflow_submission_units WHERE id=r.submission_id AND visit_id=v.id AND step_instance_id=s.id FOR UPDATE;
 PERFORM 1 FROM tw_identity.attachment_destinations WHERE id=r.destination_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Destination unavailable';END IF;
 SELECT * INTO STRICT r FROM tw_identity.workflow_attachment_reservations WHERE id=r.id FOR UPDATE;
 SELECT * INTO STRICT a FROM tw_identity.workflow_attachment_attempts_v1 WHERE reservation_id=r.id AND org_id=r.org_id FOR UPDATE;
 IF r.expires_at+interval '120 seconds'>clock_timestamp()
 OR (v.state='active' AND u.state IN ('awaiting_submission','draft') AND ((u.kind='primary' AND s.state='awaiting_submission') OR (u.kind='additional' AND s.state='in_review')))
 OR NOT tw_identity.workflow_attempt_unspent_v1(r,a)
 THEN RAISE EXCEPTION 'Closed unspent attempt required' USING errcode='40001';END IF;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=r.org_id AND NOT enforcement_enabled FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Quota unavailable';END IF;
 SELECT remaining_bytes INTO STRICT held FROM tw_identity.database_workflow_transfer_completion_v1 WHERE attempt_id=a.attempt_id AND org_id=r.org_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM tw_identity.workflow_unspent_retirements_v1 WHERE attempt_id=a.attempt_id) THEN
  IF held<>0 THEN RAISE EXCEPTION 'Retirement settlement conflict';END IF;
 ELSE
  INSERT INTO tw_identity.workflow_unspent_retirements_v1(attempt_id,org_id,reservation_id,destination_id,actor_id,session_id,visit_revision,step_revision,submission_revision)
  VALUES(a.attempt_id,r.org_id,r.id,r.destination_id,auth.uid(),(auth.jwt()->>'session_id')::uuid,v.revision,s.revision,u.revision);
  UPDATE tw_identity.database_workflow_transfer_completion_v1 SET remaining_bytes=0 WHERE attempt_id=a.attempt_id AND org_id=r.org_id;
  UPDATE tw_identity.organization_database_quota_v1 SET reserved_bytes=reserved_bytes-held WHERE org_id=r.org_id AND reserved_bytes>=held AND NOT enforcement_enabled;
  IF NOT FOUND THEN RAISE EXCEPTION 'Reserve settlement unavailable';END IF;
 END IF;
 RETURN jsonb_build_object('reservationId',r.id,'state','retired-unspent');
END $f$;
-- Advisory bounded page. Every actual retirement rechecks authorization,
-- exact closed state and the full absence-of-spend predicate under locks.
CREATE FUNCTION tw_identity.workflow_closed_reservation_page_v1(q jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
DECLARE org uuid;after_id uuid;lim integer;x record;n integer:=0;items jsonb:='[]';last_id uuid;more boolean:=false;
BEGIN
 IF NOT coalesce(tw_identity.workflow_exact_keys(q,ARRAY['organizationId','after','limit']),false)
 OR jsonb_typeof(q->'organizationId') IS DISTINCT FROM 'string' OR jsonb_typeof(q->'after') NOT IN ('null','string')
 OR NOT coalesce(tw_identity.workflow_integer(q->'limit',1,10),false) THEN RAISE EXCEPTION 'Invalid retirement page';END IF;
 org:=(q->>'organizationId')::uuid;after_id:=(q->>'after')::uuid;lim:=(q->>'limit')::integer;
 PERFORM tw_identity.workflow_retirement_owner_v1(org);
 FOR x IN SELECT r.id,r.group_id,r.submission_id,r.field_id,r.expected_bytes,
 CASE WHEN a.attempt_id IS NULL THEN 'closed-unclaimed' ELSE 'closed-unspent' END AS kind
 FROM tw_identity.workflow_attachment_reservations r
 JOIN tw_identity.workflow_visits v ON v.id=r.visit_id AND v.org_id=r.org_id AND v.application_id=r.application_id AND v.group_id=r.group_id
 JOIN tw_identity.workflow_step_instances s ON s.id=r.step_instance_id AND s.visit_id=v.id
 JOIN tw_identity.workflow_submission_units u ON u.id=r.submission_id AND u.visit_id=v.id AND u.step_instance_id=s.id
 LEFT JOIN tw_identity.workflow_attachment_attempts_v1 a ON a.reservation_id=r.id
 WHERE r.org_id=org AND (after_id IS NULL OR r.id>after_id) AND r.expires_at+interval '120 seconds'<=clock_timestamp()
 AND NOT (v.state='active' AND u.state IN ('awaiting_submission','draft') AND ((u.kind='primary' AND s.state='awaiting_submission') OR (u.kind='additional' AND s.state='in_review')))
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_cancellations_v1 WHERE reservation_id=r.id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_retirements_v1 WHERE reservation_id=r.id)
 AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_unspent_retirements_v1 WHERE reservation_id=r.id)
 AND CASE WHEN a.attempt_id IS NULL THEN tw_identity.workflow_unclaimed_reservation_v1(r) ELSE tw_identity.workflow_attempt_unspent_v1(r,a) END
 ORDER BY r.id LIMIT lim+1
 LOOP
  IF n=lim THEN more:=true;EXIT;END IF;
  items:=items||jsonb_build_array(jsonb_build_object('reservationId',x.id,'groupId',x.group_id,'submissionId',x.submission_id,'fieldId',x.field_id,'bytes',x.expected_bytes,'kind',x.kind));
  n:=n+1;last_id:=x.id;
 END LOOP;
 RETURN jsonb_build_object('organizationId',org,'items',items,'nextAfter',CASE WHEN more THEN last_id ELSE NULL END);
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
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_generation_identity_v1','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_attempts_v1','workflow_attachment_cancellations_v1','workflow_attachment_dispatch_v1','workflow_attachment_observations_v1','workflow_attachment_publications_v1','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_multipart_dispatch_v1','workflow_multipart_observations_v1','workflow_optional_closures','workflow_owner_deletions','workflow_recovery_jobs_v1','workflow_recovery_renewals_v1','workflow_recovery_rechecks_v1','workflow_recovery_recheck_opens_v1','workflow_removal_evidence_v1','workflow_attachment_retirements_v1','workflow_unspent_retirements_v1','workflow_recovery_opens_v1','workflow_recovery_evidence_v1','workflow_removal_approvals_v1','workflow_removal_spends_v1','workflow_removal_terminals_v1','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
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













CREATE TRIGGER zz_database_quota_v1 AFTER INSERT OR UPDATE OR DELETE ON tw_identity.workflow_unspent_retirements_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.account_database_quota_v1();
CREATE TRIGGER zz_database_quota_no_truncate_v1 BEFORE TRUNCATE ON tw_identity.workflow_unspent_retirements_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
create or replace function tw_identity.destination_charged_bytes(p_destination uuid) returns numeric
language sql stable security definer set search_path='' as $$
 select coalesce((select sum(expected_bytes) from tw_identity.attachment_reservations where destination_id=p_destination and released_at is null),0)
 + coalesce((select sum(expected_bytes) from tw_identity.approval_output_reservations where destination_id=p_destination and released_at is null),0)
 + coalesce((select sum(expected_bytes) from tw_identity.workflow_attachment_reservations r where r.destination_id=p_destination AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_unspent_retirements_v1 x JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=x.attempt_id AND h.org_id=x.org_id AND h.remaining_bytes=0 WHERE x.reservation_id=r.id) and not exists(select 1 from tw_identity.workflow_attachment_retirements_v1 x where x.reservation_id=r.id and x.kind='closed-unclaimed') and not exists(select 1 from tw_identity.workflow_attachment_cancellations_v1 c where c.reservation_id=r.id) and not exists(select 1 from tw_identity.workflow_removal_terminals_v1 t join tw_identity.database_workflow_transfer_completion_v1 h on h.attempt_id=t.attempt_id and h.org_id=t.org_id and h.remaining_bytes=0 where t.reservation_id=r.id)),0)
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
 select count(*) into n from tw_identity.workflow_attachment_reservations r where r.submission_id=u.id and r.field_id=new.field_id AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_unspent_retirements_v1 x JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=x.attempt_id AND h.org_id=x.org_id AND h.remaining_bytes=0 WHERE x.reservation_id=r.id) and not exists(select 1 from tw_identity.workflow_attachment_retirements_v1 x where x.reservation_id=r.id) and not exists(select 1 from tw_identity.workflow_attachment_cancellations_v1 c where c.reservation_id=r.id) and not exists(select 1 from tw_identity.workflow_removal_terminals_v1 t join tw_identity.database_workflow_transfer_completion_v1 h on h.attempt_id=t.attempt_id and h.org_id=t.org_id and h.remaining_bytes=0 where t.reservation_id=r.id);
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
 where NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 p JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=p.attempt_id AND h.org_id=p.org_id WHERE p.attempt_id=a.attempt_id AND p.org_id=a.org_id AND h.remaining_bytes=0) AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_removal_terminals_v1 t JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=t.attempt_id AND h.org_id=t.org_id AND h.remaining_bytes=0 WHERE t.attempt_id=a.attempt_id AND t.org_id=a.org_id) AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_unspent_retirements_v1 x JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=x.attempt_id AND h.org_id=x.org_id AND h.remaining_bytes=0 WHERE x.reservation_id=r.id);
 select count(*),coalesce(sum(r.expected_bytes),0) into wdn,wdt
 from tw_identity.workflow_attachment_attempts_v1 a join tw_identity.workflow_attachment_reservations r on r.id=a.reservation_id
 where a.destination_id=p_destination AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_attachment_publications_v1 p JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=p.attempt_id AND h.org_id=p.org_id WHERE p.attempt_id=a.attempt_id AND p.org_id=a.org_id AND h.remaining_bytes=0) AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_removal_terminals_v1 t JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=t.attempt_id AND h.org_id=t.org_id AND h.remaining_bytes=0 WHERE t.attempt_id=a.attempt_id AND t.org_id=a.org_id) AND NOT EXISTS(SELECT 1 FROM tw_identity.workflow_unspent_retirements_v1 x JOIN tw_identity.database_workflow_transfer_completion_v1 h ON h.attempt_id=x.attempt_id AND h.org_id=x.org_id AND h.remaining_bytes=0 WHERE x.reservation_id=r.id);
 if n+wn+p_new_count>g.max_held_attempts or total+wt+p_new_bytes>g.max_held_bytes
 or dn+wdn+p_new_count>d.max_held_attempts or dt+wdt+p_new_bytes>d.max_held_bytes then
  raise exception 'Storage admission capacity exceeded' using errcode='40001';
 end if;
end $f$;




REVOKE ALL ON FUNCTION tw_identity.workflow_attempt_unspent_v1(tw_identity.workflow_attachment_reservations,tw_identity.workflow_attachment_attempts_v1),tw_identity.workflow_unspent_freeze_guard_v1(),tw_identity.workflow_retirement_owner_v1(uuid),tw_identity.workflow_retire_unspent_v1(jsonb),tw_identity.workflow_closed_reservation_page_v1(jsonb) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner,tw_attachment_service,tw_attachment_cleanup,tw_storage_v2_registry_owner;
CREATE OR REPLACE FUNCTION tw_attachment_http_private.authorize_workflow_storage_call_v1(p_expected_operation text, p_envelope text, p_signature text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 key_bytes bytea; expected_mac bytea; supplied_mac bytea; delta integer:=0; i integer;
 e jsonb; actor_id uuid; session_id text; proof_nonce uuid; expires bigint; ts bigint;
BEGIN
 IF session_user<>'authenticator' OR current_setting('role',true) IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'role' IS DISTINCT FROM 'authenticated'
 OR auth.jwt()->>'iss' IS DISTINCT FROM 'https://aqrhqluszkaljzcfogdo.supabase.co/auth/v1'
 OR auth.jwt()->'aud' IS DISTINCT FROM '"authenticated"'::jsonb
 OR auth.jwt()->'is_anonymous' IS DISTINCT FROM 'false'::jsonb
 OR p_expected_operation IS NULL OR NOT p_expected_operation=ANY(ARRAY['workflow.claim','workflow.spend','workflow.observe','workflow.storedTarget','workflow.publish','workflow.receipt','workflow.resolveDestination','workflow.reserve','workflow.page','workflow.downloadTarget','workflow.receiptLookup','workflow.cancel','workflow.reservationPage','workflow.multipartDiscover','workflow.multipartClaim','workflow.multipartWork','workflow.multipartSpend','workflow.multipartObserve','workflow.multipartStoredTarget','workflow.multipartPublish','workflow.recoveryApprove','workflow.recoveryOpen','workflow.recoveryObserve','workflow.removalApprove','workflow.removalTarget','workflow.removalSpend','workflow.removalTerminal','workflow.recoveryJobs','workflow.recoveryRenew','workflow.removalRenew','workflow.recoveryRecheckApprove','workflow.recoveryRecheckOpen','workflow.recoveryRecheckObserve','workflow.removalEvidence','workflow.removalSettle','workflow.detach','workflow.retireClosed','workflow.closedReservationPage','workflow.retireUnspent'])
 OR p_envelope IS NULL OR octet_length(p_envelope) NOT BETWEEN 1 AND 16384
 OR p_signature IS NULL OR p_signature!~'^[a-f0-9]{64}$'
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 actor_id:=tw_identity.actor();
 session_id:=auth.jwt()->>'session_id';
 IF session_id IS NULL OR session_id!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR NOT EXISTS(SELECT 1 FROM tw_identity.principals p WHERE p.id=actor_id AND p.state='active')
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry r WHERE r.subject=actor_id)
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 SELECT k.key_material INTO key_bytes FROM tw_attachment_http_private.user_storage_proof_key k WHERE singleton;
 IF key_bytes IS NULL THEN RAISE EXCEPTION 'Storage authorization unavailable' USING errcode='42501';END IF;
 expected_mac:=extensions.hmac(convert_to('talaworks-workflow-storage-proof-v1'||chr(10)||p_envelope,'UTF8'),key_bytes,'sha256');
 supplied_mac:=decode(p_signature,'hex');
 FOR i IN 0..31 LOOP
  delta:=delta | (get_byte(expected_mac,i) # get_byte(supplied_mac,i));
 END LOOP;
 IF delta<>0 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 e:=p_envelope::jsonb;
 IF jsonb_typeof(e) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 IF (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(e) k) IS DISTINCT FROM 'actorId,expiresAt,nonce,operation,payload,sessionId,version'
 OR e->'version' IS DISTINCT FROM '1'::jsonb
 OR e->'actorId' IS DISTINCT FROM to_jsonb(actor_id::text)
 OR e->'sessionId' IS DISTINCT FROM to_jsonb(session_id)
 OR e->'operation' IS DISTINCT FROM to_jsonb(p_expected_operation)
 OR jsonb_typeof(e->'payload') IS DISTINCT FROM 'object'
 OR (e->'payload') ?| ARRAY['p_actor','p_session']
 OR jsonb_typeof(e->'nonce') IS DISTINCT FROM 'string'
 OR e->>'nonce'!~'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
 OR jsonb_typeof(e->'expiresAt') IS DISTINCT FROM 'number'
 OR e->>'expiresAt'!~'^[1-9][0-9]{0,11}$'
 THEN RAISE EXCEPTION 'Storage authorization denied' USING errcode='42501';END IF;
 ts:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 expires:=(e->>'expiresAt')::bigint; proof_nonce:=(e->>'nonce')::uuid;
 IF expires<=ts OR expires>ts+60 THEN RAISE EXCEPTION 'Storage authorization expired' USING errcode='42501';END IF;
 -- Bounded removal of expired nonces only; no file/attempt/quota release.
 DELETE FROM tw_attachment_http_private.user_storage_proof_nonce n
 WHERE n.nonce IN (SELECT x.nonce FROM tw_attachment_http_private.user_storage_proof_nonce x
 WHERE x.expires_at<=ts ORDER BY x.expires_at,x.nonce LIMIT 64 FOR UPDATE SKIP LOCKED);
 INSERT INTO tw_attachment_http_private.user_storage_proof_nonce(nonce,expires_at) VALUES(proof_nonce,expires) ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RAISE EXCEPTION 'Storage authorization replay denied' USING errcode='42501';END IF;
 RETURN e;
END $function$
;











CREATE OR REPLACE FUNCTION tw_attachment_http_private.dispatch_workflow_storage_v1(p_operation text,p_envelope text,p_signature text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $dispatch$
DECLARE e jsonb;v jsonb;expected text;prior_context text;result jsonb;
BEGIN
 -- Even valid proof is not permission to activate this candidate.
 IF NOT EXISTS(SELECT 1 FROM tw_identity.data_intake_gate WHERE singleton AND CASE WHEN p_operation IN ('workflow.page','workflow.downloadTarget') THEN workflow_attachment_reads_enabled WHEN p_operation IN ('workflow.detach','workflow.retireClosed','workflow.closedReservationPage','workflow.retireUnspent') THEN workflow_attachment_retirement_enabled WHEN p_operation IN ('workflow.cancel','workflow.reservationPage') THEN workflow_attachment_cancellation_enabled WHEN p_operation IN ('workflow.recoveryApprove','workflow.recoveryOpen','workflow.recoveryObserve','workflow.recoveryJobs','workflow.recoveryRenew','workflow.recoveryRecheckApprove','workflow.recoveryRecheckOpen','workflow.recoveryRecheckObserve') THEN workflow_attachment_recovery_enabled WHEN p_operation IN ('workflow.removalApprove','workflow.removalTarget','workflow.removalSpend','workflow.removalTerminal','workflow.removalRenew','workflow.removalEvidence','workflow.removalSettle') THEN workflow_attachment_recovery_enabled AND workflow_attachment_removal_enabled WHEN p_operation IN ('workflow.multipartDiscover','workflow.multipartClaim','workflow.multipartWork','workflow.multipartSpend','workflow.multipartObserve','workflow.multipartStoredTarget','workflow.multipartPublish') THEN workflow_attachment_multipart_enabled AND workflow_attachment_transfers_enabled WHEN p_operation='workflow.reserve' THEN workflow_attachment_reservations_enabled AND workflow_attachment_ownership_enabled AND workflow_attachment_transfers_enabled ELSE workflow_attachment_transfers_enabled END)
 THEN RAISE EXCEPTION 'Workflow storage unavailable' USING errcode='42501';END IF;
 prior_context:=current_setting('tw.user_storage_context',true);
 e:=tw_attachment_http_private.begin_workflow_storage_call_v1(p_operation,p_envelope,p_signature);
 v:=e->'payload';
 expected:=CASE p_operation
  WHEN 'workflow.closedReservationPage' THEN 'p_request'
  WHEN 'workflow.retireUnspent' THEN 'p_request'
  WHEN 'workflow.detach' THEN 'p_request'
  WHEN 'workflow.retireClosed' THEN 'p_request'
  WHEN 'workflow.recoveryRecheckApprove' THEN 'p_request'
  WHEN 'workflow.recoveryRecheckOpen' THEN 'p_request'
  WHEN 'workflow.recoveryRecheckObserve' THEN 'p_request'
  WHEN 'workflow.removalEvidence' THEN 'p_request'
  WHEN 'workflow.removalSettle' THEN 'p_request'
  WHEN 'workflow.recoveryJobs' THEN 'p_request'
  WHEN 'workflow.recoveryRenew' THEN 'p_request'
  WHEN 'workflow.removalRenew' THEN 'p_request'
  WHEN 'workflow.removalApprove' THEN 'p_request'
  WHEN 'workflow.removalTarget' THEN 'p_request'
  WHEN 'workflow.removalSpend' THEN 'p_request'
  WHEN 'workflow.removalTerminal' THEN 'p_request'
  WHEN 'workflow.recoveryApprove' THEN 'p_request'
  WHEN 'workflow.recoveryOpen' THEN 'p_request'
  WHEN 'workflow.recoveryObserve' THEN 'p_request'
  WHEN 'workflow.multipartDiscover' THEN 'p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartClaim' THEN 'p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartWork' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartSpend' THEN 'p_attempt,p_destination,p_fingerprint,p_intent,p_mode,p_operation,p_part_sha1,p_part_sha256,p_request,p_sequence'
  WHEN 'workflow.multipartObserve' THEN 'p_attempt,p_destination,p_fingerprint,p_intent,p_mode,p_operation,p_provider,p_request,p_result'
  WHEN 'workflow.multipartStoredTarget' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.multipartPublish' THEN 'p_attempt,p_bytes,p_destination,p_fingerprint,p_generation,p_mime,p_mode,p_request,p_sha256'
  WHEN 'workflow.cancel' THEN 'p_request'
  WHEN 'workflow.reservationPage' THEN 'p_after,p_limit,p_request'
  WHEN 'workflow.reserve' THEN 'p_request'
  WHEN 'workflow.page' THEN 'p_after,p_limit,p_request'
  WHEN 'workflow.downloadTarget' THEN 'p_attachment,p_request'
  WHEN 'workflow.receiptLookup' THEN 'p_request'
  WHEN 'workflow.resolveDestination' THEN 'p_request'
  WHEN 'workflow.claim' THEN 'p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.spend' THEN 'p_attempt,p_destination,p_fingerprint,p_intent,p_mode,p_operation,p_request'
  WHEN 'workflow.observe' THEN 'p_attempt,p_destination,p_fingerprint,p_generation,p_intent,p_mode,p_operation,p_request,p_result'
  WHEN 'workflow.storedTarget' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  WHEN 'workflow.publish' THEN 'p_attempt,p_bytes,p_destination,p_fingerprint,p_generation,p_mime,p_mode,p_request,p_sha256'
  WHEN 'workflow.receipt' THEN 'p_attempt,p_destination,p_fingerprint,p_mode,p_request'
  ELSE NULL END;
 IF expected IS NULL OR (SELECT string_agg(k,',' ORDER BY k COLLATE "C") FROM jsonb_object_keys(v) k) IS DISTINCT FROM expected
 OR EXISTS(SELECT 1 FROM jsonb_each(v) j WHERE CASE WHEN j.key='p_request' THEN jsonb_typeof(j.value)<>'object' WHEN j.key IN ('p_bytes','p_limit','p_sequence') THEN jsonb_typeof(j.value)<>'number' WHEN j.key IN ('p_after','p_part_sha1','p_part_sha256') THEN jsonb_typeof(j.value) NOT IN ('string','null') ELSE jsonb_typeof(j.value)<>'string' END)
 THEN RAISE EXCEPTION 'Invalid workflow proof payload' USING errcode='42501';END IF;
 CASE p_operation
  WHEN 'workflow.closedReservationPage' THEN result:=tw_identity.workflow_closed_reservation_page_v1(v->'p_request');
  WHEN 'workflow.retireUnspent' THEN result:=tw_identity.workflow_retire_unspent_v1(v->'p_request');
  WHEN 'workflow.detach' THEN result:=tw_identity.workflow_detach_draft_attachment_v1(v->'p_request');
  WHEN 'workflow.retireClosed' THEN result:=tw_identity.workflow_retire_closed_reservation_v1(v->'p_request');
  WHEN 'workflow.recoveryRecheckApprove' THEN result:=tw_identity.workflow_recovery_recheck_approve_v1(v->'p_request');
  WHEN 'workflow.recoveryRecheckOpen' THEN result:=tw_identity.workflow_recovery_recheck_open_v1(v->'p_request');
  WHEN 'workflow.recoveryRecheckObserve' THEN result:=to_jsonb(tw_identity.workflow_recovery_recheck_observe_v1(v->'p_request'));
  WHEN 'workflow.removalEvidence' THEN result:=tw_identity.workflow_removal_evidence_command_v1(v->'p_request');
  WHEN 'workflow.removalSettle' THEN result:=tw_identity.workflow_removal_settle_evidence_v1(v->'p_request');
  WHEN 'workflow.recoveryJobs' THEN result:=tw_identity.workflow_recovery_jobs_page_v1(v->'p_request');
  WHEN 'workflow.recoveryRenew' THEN result:=tw_identity.workflow_recovery_renew_v1('inspection',v->'p_request');
  WHEN 'workflow.removalRenew' THEN result:=tw_identity.workflow_recovery_renew_v1('removal',v->'p_request');
  WHEN 'workflow.removalApprove' THEN result:=tw_identity.workflow_signed_removal_v1('removalApprove',v->'p_request');
  WHEN 'workflow.removalTarget' THEN result:=tw_identity.workflow_signed_removal_v1('removalTarget',v->'p_request');
  WHEN 'workflow.removalSpend' THEN result:=tw_identity.workflow_signed_removal_v1('removalSpend',v->'p_request');
  WHEN 'workflow.removalTerminal' THEN result:=tw_identity.workflow_signed_removal_v1('removalTerminal',v->'p_request');
  WHEN 'workflow.recoveryApprove' THEN result:=tw_identity.workflow_recovery_approve_v1(v->'p_request');
  WHEN 'workflow.recoveryOpen' THEN result:=tw_identity.workflow_recovery_open_v1(v->'p_request');
  WHEN 'workflow.recoveryObserve' THEN result:=to_jsonb(tw_identity.workflow_recovery_observe_v1(v->'p_request'));
  WHEN 'workflow.multipartDiscover' THEN result:=tw_identity.workflow_multipart_discover_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint');
  WHEN 'workflow.multipartClaim' THEN result:=tw_identity.workflow_multipart_claim_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint');
  WHEN 'workflow.multipartWork' THEN result:=tw_identity.workflow_multipart_work_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  WHEN 'workflow.multipartSpend' THEN result:=to_jsonb(tw_identity.workflow_multipart_spend_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,(v->>'p_sequence')::integer,v->>'p_intent',v->>'p_part_sha1',v->>'p_part_sha256'));
  WHEN 'workflow.multipartObserve' THEN result:=to_jsonb(tw_identity.workflow_multipart_observe_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,v->>'p_intent',v->>'p_provider',v->>'p_result'));
  WHEN 'workflow.multipartStoredTarget' THEN result:=tw_identity.workflow_multipart_stored_target_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  WHEN 'workflow.multipartPublish' THEN result:=tw_identity.workflow_multipart_publish_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,v->>'p_generation',(v->>'p_bytes')::bigint,v->>'p_sha256',v->>'p_mime');
  WHEN 'workflow.cancel' THEN result:=tw_identity.workflow_cancel_unclaimed_v1(v->'p_request');
  WHEN 'workflow.reservationPage' THEN result:=tw_identity.workflow_reservation_page_v1(v->'p_request',(v->>'p_after')::uuid,(v->>'p_limit')::integer);
  WHEN 'workflow.reserve' THEN result:=tw_identity.workflow_signed_reserve_v1(v->'p_request');
  WHEN 'workflow.page' THEN result:=tw_identity.workflow_signed_read_v1(v->'p_request',(v->>'p_after')::uuid,(v->>'p_limit')::integer,NULL::uuid);
  WHEN 'workflow.downloadTarget' THEN result:=tw_identity.workflow_signed_read_v1(v->'p_request',NULL::uuid,NULL::integer,(v->>'p_attachment')::uuid);
  WHEN 'workflow.receiptLookup' THEN result:=tw_identity.workflow_signed_receipt_lookup_v1(v->'p_request');
  WHEN 'workflow.resolveDestination' THEN result:=tw_identity.workflow_private_resolve_destination_v1(v->'p_request');
  WHEN 'workflow.claim' THEN result:=tw_identity.workflow_private_claim_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint');
  WHEN 'workflow.spend' THEN result:=to_jsonb(tw_identity.workflow_private_spend_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,v->>'p_intent'));
  WHEN 'workflow.observe' THEN result:=to_jsonb(tw_identity.workflow_private_observe_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,(v->>'p_operation')::uuid,v->>'p_intent',v->>'p_generation',v->>'p_result'));
  WHEN 'workflow.storedTarget' THEN result:=tw_identity.workflow_private_stored_target_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  WHEN 'workflow.publish' THEN result:=tw_identity.workflow_private_publish_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid,v->>'p_generation',(v->>'p_bytes')::bigint,v->>'p_sha256',v->>'p_mime');
  WHEN 'workflow.receipt' THEN result:=tw_identity.workflow_private_publication_receipt_v1(v->'p_request',(v->>'p_destination')::uuid,v->>'p_mode',v->>'p_fingerprint',(v->>'p_attempt')::uuid);
  ELSE RAISE EXCEPTION 'Workflow operation denied' USING errcode='42501';
 END CASE;
 PERFORM set_config('tw.user_storage_context',coalesce(prior_context,''),true);
 RETURN result;
END $dispatch$;










COMMIT;
