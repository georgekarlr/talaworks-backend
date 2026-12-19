-- Keep enrollment, owner reads and record admission on the same allowance.
-- A paused workspace keeps usage, reservations and enforcement state.
-- No quota rows are modified and enrollment remains an explicit action.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

CREATE OR REPLACE FUNCTION tw_identity.organization_database_capacity_v1(p_org uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a uuid:=tw_identity.actor();result jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM tw_identity.organizations o JOIN tw_identity.memberships m ON m.org_id=o.id AND m.principal_id=o.owner_id WHERE o.id=p_org AND o.owner_id=a AND o.status='active' AND m.status='active') THEN RAISE EXCEPTION 'Access denied' USING errcode='42501';END IF;
 WITH effective AS (
  SELECT q.org_id,q.used_bytes,q.reserved_bytes,q.enforcement_enabled,
   c.extra_db AS additional_gb, (1::bigint+c.extra_db)*1000000000 AS limit_bytes
  FROM tw_identity.organization_database_quota_v1 q LEFT JOIN tw_billing_private.storage_capacity_v1(p_org,statement_timestamp()) c ON true
  WHERE q.org_id=p_org
 )
 SELECT jsonb_build_object('organizationId',q.org_id,'measurementVersion','logical-json-v1','includedGb',CASE WHEN q.additional_gb IS NOT NULL THEN 1 ELSE NULL END,'additionalGb',q.additional_gb,'extensionMonthlyCents',q.additional_gb::bigint*100,'limitBytes',q.limit_bytes,'usedBytes',q.used_bytes,'reservedBytes',q.reserved_bytes,'availableBytes',CASE WHEN q.limit_bytes IS NULL THEN NULL ELSE greatest(0,q.limit_bytes-q.used_bytes-q.reserved_bytes) END,'enforcementEnabled',q.enforcement_enabled)
 INTO STRICT result FROM effective q;
 RETURN result;
END $function$;

CREATE OR REPLACE FUNCTION tw_identity.guard_data_only_quota_activation_v2()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE allowance bigint; database_limit bigint;
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.enforcement_enabled OR NEW.policy_mode<>'data_only' THEN RAISE EXCEPTION 'Enroll quota after organization creation' USING errcode='42501';END IF;
  RETURN NEW;
 END IF;
 IF OLD.enforcement_enabled AND (NOT NEW.enforcement_enabled OR NEW.policy_mode IS DISTINCT FROM OLD.policy_mode) THEN RAISE EXCEPTION 'Quota policy transition requires migration' USING errcode='42501';END IF;
 IF NOT NEW.enforcement_enabled AND NEW.policy_mode IS DISTINCT FROM OLD.policy_mode THEN RAISE EXCEPTION 'Set mode only on enrollment' USING errcode='42501';END IF;
 IF NOT OLD.enforcement_enabled AND NEW.enforcement_enabled THEN
  -- additional_gb is the immutable package quantity for this enrollment.
  -- Include active extensions only in the computed limit, never in that field.
  SELECT (1::bigint+c.extra_db)*1000000000 INTO database_limit
  FROM tw_billing_private.storage_capacity_v1(NEW.org_id,clock_timestamp()) c
  WHERE c.base_db=NEW.additional_gb;
  IF session_user<>'postgres' OR current_user<>'postgres' OR database_limit IS NULL
   OR NEW.used_bytes+NEW.reserved_bytes>database_limit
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
END $function$;
