-- INACTIVE SOURCE CANDIDATE. No execution by startup or deployment.
-- Requires the D3-aware 55-table quota baseline, not the original 38-table one.
-- Nonpayment portions of historical 13D20B/C/D, source 061cdae4fd9b6907623b73e5d57b55412edda2fc.
-- Existing private role prerequisites remain mandatory. No new caller grants.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
SET LOCAL timezone='UTC';
SET LOCAL datestyle='ISO, YMD';
LOCK TABLE
 tw_identity.approval_output_drafts,
 tw_identity.approval_output_releases,
 tw_identity.approval_output_reservations,
 tw_identity.approval_output_rule_versions,
 tw_identity.attachment_destinations,
 tw_identity.attachment_reservations,
 tw_identity.attachment_rule_versions,
 tw_identity.attachment_transfer_attempts,
 tw_identity.audit,
 tw_identity.byos_destination_bindings,
 tw_identity.committed_attachments,
 tw_identity.data_case_events,
 tw_identity.data_case_workflow,
 tw_identity.data_intake_gate,
 tw_identity.data_submissions,
 tw_identity.group_applicants,
 tw_identity.group_attachment_plans,
 tw_identity.group_grants,
 tw_identity.group_intake_settings,
 tw_identity.groups,
 tw_identity.intake_rule_versions,
 tw_identity.invitations,
 tw_identity.managed_destination_bindings,
 tw_identity.memberships,
 tw_identity.multipart_upload_parts,
 tw_identity.multipart_upload_sessions,
 tw_identity.organization_database_quota_v1,
 tw_identity.organizations,
 tw_identity.storage_attempt_budget_v2,
 tw_identity.storage_attempts_v2,
 tw_identity.storage_destination_budget_v2,
 tw_identity.storage_dispatch_v2,
 tw_identity.storage_object_identity_v2,
 tw_identity.storage_recovery_jobs_v2,
 tw_identity.storage_retained_capacity_v2,
 tw_identity.workflow_admissions,
 tw_identity.workflow_applications,
 tw_identity.workflow_attachment_reservation_receipts,
 tw_identity.workflow_attachment_reservations,
 tw_identity.workflow_chat_entries,
 tw_identity.workflow_forms,
 tw_identity.workflow_optional_closures,
 tw_identity.workflow_owner_deletions,
 tw_identity.workflow_route_acceptances,
 tw_identity.workflow_routes,
 tw_identity.workflow_step_assignments,
 tw_identity.workflow_step_instances,
 tw_identity.workflow_steps,
 tw_identity.workflow_submission_units,
 tw_identity.workflow_transition_receipts,
 tw_identity.workflow_versions,
 tw_identity.workflow_visits
 IN SHARE ROW EXCLUSIVE MODE;
DO $completion_preflight$
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 OR (SELECT array_agg(c.relname::text ORDER BY c.relname COLLATE "C") FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p')) IS DISTINCT FROM ARRAY['approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','challenge_config','challenges','committed_attachments','data_case_events','data_case_workflow','data_intake_gate','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','identities','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organization_database_quota_v1','organizations','principals','storage_attempt_budget_v2','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_retained_capacity_v2','workflow_admissions','workflow_applications','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits']
 OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='tw_identity' AND c.relkind IN ('r','p') AND (c.relowner<>'postgres'::regrole OR NOT c.relrowsecurity OR c.relforcerowsecurity OR c.relkind<>'r'))
 OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_dispatch_v2)
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE reserved_bytes<>0 OR enforcement_enabled)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_identity.storage_retained_capacity_v2 WHERE enabled)
 THEN RAISE EXCEPTION 'Compatible inactive D3 accounting and empty canonical attempt ledger required';END IF;
 -- Do not replace a missing, partial or unexpectedly extended meter.
 IF (SELECT array_agg(c.relname::text ORDER BY c.relname COLLATE "C")
     FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace
     WHERE n.nspname='tw_identity' AND NOT t.tgisinternal AND t.tgname='zz_database_quota_v1'
       AND t.tgfoid=to_regprocedure('tw_identity.account_database_quota_v1()') AND t.tgenabled='O')
   IS DISTINCT FROM ARRAY['approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits']
 OR (SELECT array_agg(c.relname::text ORDER BY c.relname COLLATE "C")
     FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace
     WHERE n.nspname='tw_identity' AND NOT t.tgisinternal AND t.tgname='zz_database_quota_no_truncate_v1'
       AND t.tgfoid=to_regprocedure('tw_identity.deny_unmetered_database_truncate_v1()') AND t.tgenabled='O')
   IS DISTINCT FROM ARRAY['approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organization_database_quota_v1','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits']
 THEN RAISE EXCEPTION 'D3 accounting trigger inventory changed';END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.organizations o LEFT JOIN tw_identity.organization_database_quota_v1 q ON q.org_id=o.id WHERE q.org_id IS NULL)
 THEN RAISE EXCEPTION 'Organization accounting baseline incomplete';END IF;
END $completion_preflight$;

-- Auxiliary rows are platform coordination metadata, not a second logical charge.
CREATE TABLE tw_identity.database_attempt_completion_v1(
 attempt_id uuid PRIMARY KEY REFERENCES tw_identity.storage_attempts_v2(attempt_id),
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 initial_bytes bigint NOT NULL CHECK(initial_bytes BETWEEN 69632 AND 41033728),
 remaining_bytes bigint NOT NULL CHECK(remaining_bytes BETWEEN 0 AND initial_bytes)
);
ALTER TABLE tw_identity.database_attempt_completion_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.database_attempt_completion_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE TRIGGER attempt_completion_no_truncate BEFORE TRUNCATE ON tw_identity.database_attempt_completion_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
-- Internal coordination row is platform metadata, not a second charged
-- tenant row. Only the existing accounting trigger updates the reserve.

CREATE TABLE tw_identity.database_case_completion_v1(
 submission_id uuid PRIMARY KEY REFERENCES tw_identity.data_submissions(id),
 org_id uuid NOT NULL REFERENCES tw_identity.organizations(id),
 initial_bytes bigint NOT NULL CHECK(initial_bytes=32768),
 remaining_bytes bigint NOT NULL CHECK(remaining_bytes BETWEEN 0 AND initial_bytes)
);
ALTER TABLE tw_identity.database_case_completion_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE tw_identity.database_case_completion_v1 FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE TRIGGER case_completion_no_truncate BEFORE TRUNCATE ON tw_identity.database_case_completion_v1 FOR EACH STATEMENT EXECUTE FUNCTION tw_identity.deny_unmetered_database_truncate_v1();
-- Backfill unfinished cases without altering actual used bytes, entitlement,
-- workflow, or existing attempt reservations. Internal coordination metadata
-- is not another charged organization record.
INSERT INTO tw_identity.database_case_completion_v1(submission_id,org_id,initial_bytes,remaining_bytes)
 SELECT s.id,s.org_id,32768,32768 FROM tw_identity.data_submissions s
 WHERE s.status IN ('draft','submitted')
 AND NOT EXISTS(SELECT 1 FROM tw_identity.data_case_workflow w WHERE w.submission_id=s.id AND w.state='closed');
WITH totals AS (
 SELECT org_id,sum(remaining_bytes)::bigint AS bytes FROM tw_identity.database_case_completion_v1 GROUP BY org_id
)
UPDATE tw_identity.organization_database_quota_v1 q SET reserved_bytes=q.reserved_bytes+t.bytes FROM totals t WHERE t.org_id=q.org_id;

-- Explicitly prohibit hard enforcement until all product lifecycle holds
-- (including D3 workflow completion and recovery) are reconciled.
ALTER TABLE tw_identity.organization_database_quota_v1
 ADD CONSTRAINT quota_full_lifecycle_pending_v1 CHECK(NOT enforcement_enabled);

-- Replace the historical D2-only allowlist with the exact D3-aware list.
-- Existing D3 rows still receive ordinary logical-byte accounting. No
-- D3 completion reserve is inferred from a D2 submission or provider attempt.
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
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','workflow_admissions','workflow_applications','workflow_attachment_reservation_receipts','workflow_attachment_reservations','workflow_chat_entries','workflow_forms','workflow_optional_closures','workflow_owner_deletions','workflow_route_acceptances','workflow_routes','workflow_step_assignments','workflow_step_instances','workflow_steps','workflow_submission_units','workflow_transition_receipts','workflow_versions','workflow_visits') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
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

-- Keep attempted reservation holds even after publication; match both
-- reservation reference and opaque object identity. No provider deletion.
CREATE OR REPLACE FUNCTION tw_identity.storage_retain_attempt_charge_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF tg_op='UPDATE' THEN
  IF new.released_at IS NOT DISTINCT FROM old.released_at THEN RETURN new;END IF;
 END IF;
 IF tg_table_schema<>'tw_identity' OR tg_table_name NOT IN ('attachment_reservations','approval_output_reservations') THEN RAISE EXCEPTION 'Unexpected retention trigger';END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a WHERE (tg_table_name='attachment_reservations' AND a.applicant_reservation_id=old.id) OR (tg_table_name='approval_output_reservations' AND a.output_reservation_id=old.id) OR a.object_id=old.object_id)
 THEN RAISE EXCEPTION 'Attempted reservation capacity retained' USING errcode='40001';END IF;
 IF tg_op='DELETE' THEN RETURN old;END IF;RETURN new;
END $function$
;
REVOKE ALL ON FUNCTION tw_identity.storage_retain_attempt_charge_v2() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;

-- Verify the initial aggregate against the newly introduced private hold rows.
-- No raw tenant data leaves the database; this is part of the future migration,
-- not an intermediate test or an application startup action.
DO $completion_totals$
BEGIN
 IF EXISTS(
  SELECT 1 FROM tw_identity.organization_database_quota_v1 q
  WHERE q.reserved_bytes IS DISTINCT FROM
    (coalesce((SELECT sum(a.remaining_bytes) FROM tw_identity.database_attempt_completion_v1 a WHERE a.org_id=q.org_id),0)
    +coalesce((SELECT sum(c.remaining_bytes) FROM tw_identity.database_case_completion_v1 c WHERE c.org_id=q.org_id),0))
 ) THEN RAISE EXCEPTION 'Completion reserve aggregate mismatch';END IF;
END $completion_totals$;
COMMIT;
