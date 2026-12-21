-- 13D20H: organization-scoped file-enabled paid admission.
-- Install policy only. No enrollment, destination activation or payment.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
LOCK TABLE tw_identity.data_intake_gate,tw_identity.organization_database_quota_v1,tw_identity.attachment_destinations IN SHARE ROW EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres'
 OR EXISTS(SELECT 1 FROM tw_identity.organization_database_quota_v1 WHERE enforcement_enabled)
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.value='true'::jsonb)
 THEN RAISE EXCEPTION 'Inactive enrollment foundation required';END IF;
END $guard$;
ALTER TABLE tw_identity.organization_database_quota_v1 ADD COLUMN policy_mode text NOT NULL DEFAULT 'data_only' CHECK(policy_mode IN ('data_only','files'));
-- NULL means no matching current paid term; zero is a valid BYOS-only
-- managed allowance. No usage or price information from provider accounts.
CREATE FUNCTION tw_billing_private.paid_managed_bytes_v3(p_org uuid,p_additional integer)
RETURNS bigint LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path='' AS $paid$
 SELECT i.managed_storage_tb::bigint*1000000000000::bigint
 FROM tw_billing_private.organization_entitlement e
 JOIN tw_billing_private.organization_invoices i ON i.invoice_id=e.invoice_id AND i.org_id=e.org_id
 JOIN tw_billing_private.organization_payment_receipts r ON r.invoice_id=i.invoice_id
 JOIN tw_billing_private.organization_checkout_binding c ON c.invoice_id=i.invoice_id AND c.checkout_id=r.provider_checkout_id AND c.merchant_reference=r.merchant_reference
 WHERE e.org_id=p_org AND i.additional_database_gb=p_additional
 AND i.period_start<=clock_timestamp() AND clock_timestamp()<i.period_end
 AND i.payable_currency=r.currency AND i.payable_minor=r.paid_minor AND i.merchant_reference=r.merchant_reference
$paid$;
-- Count all registered managed allocations, including disabled destinations:
-- disabling a destination is not evidence that its files have been removed.
-- All allocation mutations and admissions share the organization quota lock.
CREATE FUNCTION tw_identity.require_paid_file_allocation_v3(p_org uuid,p_additional integer,p_dest uuid)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $allocation$
DECLARE allowance bigint;mode_name text;allocated numeric;
BEGIN
 allowance:=tw_billing_private.paid_managed_bytes_v3(p_org,p_additional);
 IF allowance IS NULL THEN RAISE EXCEPTION 'Current organization subscription required' USING errcode='42501';END IF;
 SELECT mode INTO STRICT mode_name FROM tw_identity.attachment_destinations WHERE id=p_dest AND org_id=p_org;
 IF mode_name='talaworks_managed' THEN
  SELECT coalesce(sum(quota_bytes),0) INTO allocated FROM tw_identity.attachment_destinations WHERE org_id=p_org AND mode='talaworks_managed';
  IF allocated>allowance THEN RAISE EXCEPTION 'Managed organization file allocation exceeds paid allowance' USING errcode='23514';END IF;
 ELSIF mode_name<>'byos' THEN RAISE EXCEPTION 'Unsupported file destination' USING errcode='42501';END IF;
END $allocation$;
-- Completion exception is bounded per row and applies only to existing
-- domain-authorized finite transitions. No new provider attempt or
-- reservation is exempt. Existing ledger guards and RLS still apply.
CREATE FUNCTION tw_identity.file_quota_completion_v3(p_table text,p_op text,p_old jsonb,p_new jsonb,p_org uuid,p_delta bigint)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $complete$
DECLARE v_attempt uuid;v_submission uuid;v_res uuid;
BEGIN
 IF p_delta>16384 OR p_op='DELETE' THEN RETURN false;END IF;
 IF p_table='storage_attempts_v2' AND p_op='UPDATE' THEN
  RETURN coalesce((p_old-ARRAY['phase','provider_session','generation','published_at','publication_receipt','recovery_frozen_at','cleaned_at'])
   IS NOT DISTINCT FROM (p_new-ARRAY['phase','provider_session','generation','published_at','publication_receipt','recovery_frozen_at','cleaned_at']),false);
 END IF;
 IF p_table IN ('storage_dispatch_v2','storage_recovery_jobs_v2','storage_removal_jobs_v3') AND p_op IN ('INSERT','UPDATE') THEN
  v_attempt:=(p_new->>'attempt_id')::uuid;
  RETURN EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id
   WHERE a.attempt_id=v_attempt AND s.org_id=p_org);
 END IF;
 IF p_table='attachment_transfer_attempts' AND p_op='UPDATE' THEN
  RETURN coalesce((p_old-ARRAY['state','generation','stored_at','committed_at']) IS NOT DISTINCT FROM (p_new-ARRAY['state','generation','stored_at','committed_at'])
   AND EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id
    WHERE a.attempt_id=(p_new->>'attempt_id')::uuid AND a.applicant_reservation_id=(p_new->>'reservation_id')::uuid AND s.org_id=p_org),false);
 END IF;
 IF p_table='committed_attachments' AND p_op='INSERT' THEN
  RETURN EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id
   WHERE a.applicant_reservation_id=(p_new->>'reservation_id')::uuid AND a.phase='stored' AND a.published_at IS NULL AND a.cleaned_at IS NULL AND s.org_id=p_org);
 END IF;
 IF p_table='attachment_reservations' AND p_op='UPDATE' THEN
  -- Only release or mark an already reserved file for cleanup.
  RETURN coalesce((p_old-ARRAY['released_at','release_reason','cleanup_key','cleanup_requested_at']) IS NOT DISTINCT FROM (p_new-ARRAY['released_at','release_reason','cleanup_key','cleanup_requested_at'])
   AND p_old->>'released_at' IS NULL AND (p_new->>'released_at' IS NOT NULL OR (p_old->>'cleanup_requested_at' IS NULL AND p_new->>'cleanup_requested_at' IS NOT NULL)),false);
 END IF;
 IF p_table='approval_output_reservations' AND p_op='UPDATE' THEN
  IF (p_old-ARRAY['released_at','cleanup_key','cleanup_requested_at']) IS NOT DISTINCT FROM (p_new-ARRAY['released_at','cleanup_key','cleanup_requested_at'])
   AND p_old->>'released_at' IS NULL AND (p_new->>'released_at' IS NOT NULL OR (p_old->>'cleanup_requested_at' IS NULL AND p_new->>'cleanup_requested_at' IS NOT NULL)) THEN RETURN true;END IF;
  RETURN coalesce((p_old-ARRAY['generation','committed_at','attachment_id']) IS NOT DISTINCT FROM (p_new-ARRAY['generation','committed_at','attachment_id'])
   AND EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id
    WHERE a.attempt_id=(p_new->>'attempt_id')::uuid AND a.output_reservation_id=(p_new->>'id')::uuid AND s.org_id=p_org),false);
 END IF;
 IF p_table='data_submissions' AND p_op='UPDATE' AND p_old->>'status'='draft' THEN
  RETURN (p_old-ARRAY['revision','updated_at']) IS NOT DISTINCT FROM (p_new-ARRAY['revision','updated_at']);
 END IF;
 IF p_table='approval_output_drafts' AND p_op='UPDATE' THEN
  RETURN (p_old-'revision') IS NOT DISTINCT FROM (p_new-'revision');
 END IF;
 IF p_table='approval_output_releases' AND p_op='INSERT' THEN
  RETURN EXISTS(SELECT 1 FROM tw_identity.data_submissions s WHERE s.id=(p_new->>'submission_id')::uuid AND s.org_id=p_org AND s.status='submitted');
 END IF;
 IF p_table='attachment_destinations' AND p_op='UPDATE' THEN
  RETURN coalesce(p_old->>'enabled'='true' AND p_new->>'enabled'='false' AND (p_old-ARRAY['enabled','verified_at']) IS NOT DISTINCT FROM (p_new-ARRAY['enabled','verified_at']),false);
 END IF;
 IF p_table='audit' AND p_op='INSERT' THEN
  RETURN coalesce(p_new->>'event' IN ('attachment_committed','attachment_removal_requested','attachment_cleanup_completed','output_cleanup_requested'),false);
 END IF;
 RETURN false;
END $complete$;
REVOKE ALL ON FUNCTION tw_billing_private.paid_managed_bytes_v3(uuid,integer),tw_identity.require_paid_file_allocation_v3(uuid,integer,uuid),tw_identity.file_quota_completion_v3(text,text,jsonb,jsonb,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
CREATE OR REPLACE FUNCTION tw_identity.account_database_quota_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
 SET "DateStyle" TO 'ISO, YMD'
AS $function$
DECLARE before_row jsonb;after_row jsonb;old_org uuid;new_org uuid;org uuid;delta bigint;aid uuid;remaining bigint;allocated bigint:=0;consumed bigint:=0;released bigint:=0;sid uuid;case_reserve boolean:=false;case_finish boolean:=false;aux_attempt uuid;quota tw_identity.organization_database_quota_v1%rowtype;essential boolean:=false;net_growth bigint;
BEGIN
 IF TG_TABLE_SCHEMA<>'tw_identity' OR TG_TABLE_NAME NOT IN ('approval_output_drafts','approval_output_releases','approval_output_reservations','approval_output_rule_versions','attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','audit','byos_destination_bindings','committed_attachments','data_case_events','data_case_workflow','data_submissions','group_applicants','group_attachment_plans','group_grants','group_intake_settings','groups','intake_rule_versions','invitations','managed_destination_bindings','memberships','multipart_upload_parts','multipart_upload_sessions','organizations','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_removal_jobs_v3') OR TG_LEVEL<>'ROW' OR TG_WHEN<>'AFTER' THEN RAISE EXCEPTION 'Invalid quota trigger context' USING errcode='42501';END IF;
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
 -- Serialize admission and entitlement settlement on the same organization
 -- quota row. Applies only to deliberately enrolled data-only organizations.
 SELECT * INTO STRICT quota FROM tw_identity.organization_database_quota_v1 WHERE org_id=org FOR UPDATE;
 IF quota.enforcement_enabled AND quota.policy_mode='data_only' THEN
  -- Do not enter a file lifecycle under the data-only enforcement policy,
  -- including equal-size updates. Existing data-only rules are permitted.
  IF TG_TABLE_NAME IN ('attachment_destinations','attachment_reservations','attachment_rule_versions','attachment_transfer_attempts','committed_attachments','approval_output_drafts','approval_output_releases','approval_output_reservations','byos_destination_bindings','managed_destination_bindings','multipart_upload_parts','multipart_upload_sessions','storage_attempts_v2','storage_destination_budget_v2','storage_dispatch_v2','storage_object_identity_v2','storage_recovery_jobs_v2','storage_removal_jobs_v3')
  OR (TG_TABLE_NAME='group_attachment_plans' AND TG_OP<>'DELETE' AND (after_row->>'mode' IS DISTINCT FROM 'none' OR after_row->>'destination_id' IS NOT NULL))
  OR (TG_TABLE_NAME='approval_output_rule_versions' AND TG_OP<>'DELETE' AND (after_row->>'policy' IS DISTINCT FROM 'status_only' OR after_row->>'destination_id' IS NOT NULL))
  THEN RAISE EXCEPTION 'File lifecycle is unavailable for data-only quota enforcement' USING errcode='42501';END IF;
 END IF;
 -- New file reservations, claims and allocation increases are admissions.
 -- Do not use this paid-term predicate inside spend/observe/publish of
 -- already-claimed attempts; those have existing durable authorization.
 IF quota.enforcement_enabled AND quota.policy_mode='files' THEN
  IF (TG_TABLE_NAME IN ('attachment_reservations','approval_output_reservations','storage_attempts_v2') AND TG_OP='INSERT')
   OR (TG_TABLE_NAME='attachment_destinations' AND (TG_OP='INSERT' OR (TG_OP='UPDATE' AND
    ((after_row->>'quota_bytes')::bigint>(before_row->>'quota_bytes')::bigint
      OR (before_row->>'enabled'='false' AND after_row->>'enabled'='true')))))
  THEN
   PERFORM tw_identity.require_paid_file_allocation_v3(org,quota.additional_gb,
    CASE WHEN TG_TABLE_NAME='attachment_destinations' THEN (after_row->>'id')::uuid ELSE (after_row->>'destination_id')::uuid END);
  END IF;
 END IF;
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
  ELSIF TG_OP='UPDATE' AND before_row->>'status'='submitted' AND after_row->>'status'='submitted' AND (after_row-ARRAY['revision','updated_at']) IS NOT DISTINCT FROM (before_row-ARRAY['revision','updated_at']) THEN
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
 -- All case transitions still pass the original domain authorization and
 -- finite workflow. Preserve bounded completion even if a reserve estimate
 -- is exhausted or a paid term ends. Other positive growth is admission.
 IF quota.enforcement_enabled THEN
  essential:=tw_identity.data_only_quota_essential_v2(TG_TABLE_NAME,TG_OP,before_row,after_row,case_reserve,delta);
  IF quota.policy_mode='files' THEN essential:=essential OR tw_identity.file_quota_completion_v3(TG_TABLE_NAME,TG_OP,before_row,after_row,org,delta);END IF;
  net_growth:=delta+allocated-consumed-released;
  IF NOT essential AND TG_OP<>'DELETE' AND (TG_OP='INSERT' OR delta>0 OR allocated>0
   OR (TG_TABLE_NAME='groups' AND before_row->>'status' IS DISTINCT FROM after_row->>'status' AND after_row->>'status'='active')) THEN
   IF (quota.policy_mode='data_only' AND tw_billing_private.paid_database_term_matches_v2(org,quota.additional_gb) IS DISTINCT FROM true)
    OR (quota.policy_mode='files' AND tw_billing_private.paid_managed_bytes_v3(org,quota.additional_gb) IS NULL) THEN
    RAISE EXCEPTION 'Current organization subscription required' USING errcode='42501';
   END IF;
   IF net_growth>0 AND quota.used_bytes+quota.reserved_bytes+net_growth>quota.limit_bytes THEN
    RAISE EXCEPTION 'Organization database capacity unavailable' USING errcode='23514';
   END IF;
  END IF;
 END IF;
 IF delta=0 AND allocated=0 AND consumed=0 AND released=0 THEN RETURN NULL;END IF;
 UPDATE tw_identity.organization_database_quota_v1 q SET used_bytes=q.used_bytes+delta,reserved_bytes=q.reserved_bytes+allocated-consumed-released
 WHERE q.org_id=org AND q.used_bytes+delta>=0
 AND q.reserved_bytes+allocated-consumed-released>=0
 AND (delta+allocated-consumed-released<=0 OR NOT q.enforcement_enabled OR essential OR (q.limit_bytes IS NOT NULL AND q.used_bytes+q.reserved_bytes+delta+allocated-consumed-released<=q.limit_bytes));
 IF NOT FOUND THEN
  RAISE EXCEPTION 'Organization database capacity unavailable' USING errcode='23514';
 END IF;
 RETURN NULL;
END $function$
;
-- Existing activation trigger keeps its identity; add a fixed mode field
-- guarded on every change. Only explicit initial enrollment can select a
-- mode. Converting an enrolled organization requires a separate migration.
CREATE OR REPLACE FUNCTION tw_identity.guard_data_only_quota_activation_v2()
RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $activation$
DECLARE allowance bigint;
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.enforcement_enabled OR NEW.policy_mode<>'data_only' THEN RAISE EXCEPTION 'Enroll quota after organization creation' USING errcode='42501';END IF;
  RETURN NEW;
 END IF;
 IF OLD.enforcement_enabled AND (NOT NEW.enforcement_enabled OR NEW.policy_mode IS DISTINCT FROM OLD.policy_mode) THEN RAISE EXCEPTION 'Quota policy transition requires migration' USING errcode='42501';END IF;
 IF NOT NEW.enforcement_enabled AND NEW.policy_mode IS DISTINCT FROM OLD.policy_mode THEN RAISE EXCEPTION 'Set mode only on enrollment' USING errcode='42501';END IF;
 IF NOT OLD.enforcement_enabled AND NEW.enforcement_enabled THEN
  IF session_user<>'postgres' OR current_user<>'postgres' OR NEW.additional_gb IS NULL OR NEW.used_bytes+NEW.reserved_bytes>(1::bigint+NEW.additional_gb)*1000000000::bigint
   OR EXISTS(SELECT 1 FROM tw_identity.data_submissions s WHERE s.org_id=NEW.org_id AND s.status IN ('draft','submitted')
    AND NOT EXISTS(SELECT 1 FROM tw_identity.data_case_workflow w WHERE w.submission_id=s.id AND w.state='closed')
    AND NOT EXISTS(SELECT 1 FROM tw_identity.database_case_completion_v1 c WHERE c.submission_id=s.id AND c.org_id=s.org_id))
  THEN RAISE EXCEPTION 'Paid quota enrollment unavailable' USING errcode='42501';END IF;
  IF NEW.policy_mode='data_only' THEN
   IF tw_billing_private.paid_database_term_matches_v2(NEW.org_id,NEW.additional_gb) IS DISTINCT FROM true
    OR EXISTS(SELECT 1 FROM tw_identity.attachment_destinations WHERE org_id=NEW.org_id)
    OR EXISTS(SELECT 1 FROM tw_identity.group_attachment_plans WHERE org_id=NEW.org_id AND mode<>'none')
    OR EXISTS(SELECT 1 FROM tw_identity.attachment_rule_versions WHERE org_id=NEW.org_id)
    OR EXISTS(SELECT 1 FROM tw_identity.approval_output_rule_versions WHERE org_id=NEW.org_id AND policy<>'status_only')
    OR EXISTS(SELECT 1 FROM tw_identity.approval_output_drafts d JOIN tw_identity.data_submissions s ON s.id=d.submission_id WHERE s.org_id=NEW.org_id)
   THEN RAISE EXCEPTION 'Data-only quota enrollment unavailable' USING errcode='42501';END IF;
  ELSE
   allowance:=tw_billing_private.paid_managed_bytes_v3(NEW.org_id,NEW.additional_gb);
   -- Initial file enrollment only: no historical file reservation, output
   -- draft or legacy attempt needing a transition/backfill.
   IF allowance IS NULL
    OR NOT EXISTS(SELECT 1 FROM tw_identity.attachment_destinations WHERE org_id=NEW.org_id)
    OR (SELECT coalesce(sum(quota_bytes),0) FROM tw_identity.attachment_destinations WHERE org_id=NEW.org_id AND mode='talaworks_managed')>allowance
    OR EXISTS(SELECT 1 FROM tw_identity.attachment_destinations d WHERE d.org_id=NEW.org_id AND (
     NOT EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2 b WHERE b.destination_id=d.id)
     OR (d.mode='talaworks_managed' AND NOT EXISTS(SELECT 1 FROM tw_identity.managed_destination_bindings b WHERE b.destination_id=d.id))
     OR (d.mode='byos' AND NOT EXISTS(SELECT 1 FROM tw_identity.byos_destination_bindings b WHERE b.destination_id=d.id))))
    OR EXISTS(SELECT 1 FROM tw_identity.attachment_reservations WHERE org_id=NEW.org_id)
    OR EXISTS(SELECT 1 FROM tw_identity.approval_output_drafts d JOIN tw_identity.data_submissions s ON s.id=d.submission_id WHERE s.org_id=NEW.org_id)
    OR EXISTS(SELECT 1 FROM tw_identity.storage_attempts_v2 a JOIN tw_identity.data_submissions s ON s.id=a.submission_id WHERE s.org_id=NEW.org_id)
   THEN RAISE EXCEPTION 'Initial file quota enrollment unavailable' USING errcode='42501';END IF;
  END IF;
 END IF;
 RETURN NEW;
END $activation$;
DROP TRIGGER quota_data_only_activation_v2 ON tw_identity.organization_database_quota_v1;
CREATE TRIGGER quota_data_only_activation_v2 BEFORE INSERT OR UPDATE OF enforcement_enabled,policy_mode ON tw_identity.organization_database_quota_v1 FOR EACH ROW EXECUTE FUNCTION tw_identity.guard_data_only_quota_activation_v2();
CREATE FUNCTION tw_identity.enable_paid_file_quota_v3(p_org uuid)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $enroll$
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' THEN RAISE EXCEPTION 'Quota administrator required' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.organizations WHERE id=p_org AND status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Organization unavailable' USING errcode='42501';END IF;
 UPDATE tw_identity.organization_database_quota_v1 SET policy_mode='files',enforcement_enabled=true WHERE org_id=p_org AND NOT enforcement_enabled;
 IF NOT FOUND THEN RAISE EXCEPTION 'Quota enrollment unavailable' USING errcode='40001';END IF;
END $enroll$;
REVOKE ALL ON FUNCTION tw_identity.enable_paid_file_quota_v3(uuid),tw_identity.guard_data_only_quota_activation_v2() FROM PUBLIC,anon,authenticated,service_role,authenticator,supabase_auth_admin,tw_attachment_http_transfer,tw_attachment_http_cleanup,tw_attachment_http_owner,tw_attachment_http_cleanup_owner,tw_attachment_http_guard_owner,tw_attachment_http_hook_owner;
