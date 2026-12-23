-- Review only. Requires independent storage, file quota admission and managed destinations.
-- No enrollment, access grants, destination activation or removal of stored data.
BEGIN;
SET LOCAL lock_timeout='5s';

-- The quota trigger holds the organization quota lock before calling this
-- function for new reservations, provider attempts and allocation increases.
-- Charges already sit inside each assignment. Never add the two together.
CREATE OR REPLACE FUNCTION tw_identity.require_paid_file_allocation_v3(p_org uuid,p_additional integer,p_dest uuid)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path='' AS $allocation$
DECLARE allowance bigint; mode_name text; allocated numeric;
BEGIN
 allowance:=tw_billing_private.paid_managed_bytes_v3(p_org,p_additional);
 IF allowance IS NULL THEN RAISE EXCEPTION 'Current organization subscription required' USING errcode='42501'; END IF;
 SELECT mode INTO STRICT mode_name FROM tw_identity.attachment_destinations WHERE id=p_dest AND org_id=p_org;
 IF mode_name='byos' THEN RETURN; END IF;
 IF mode_name IS DISTINCT FROM 'talaworks_managed' THEN RAISE EXCEPTION 'Unsupported file destination' USING errcode='42501'; END IF;
 SELECT coalesce(sum(quota_bytes),0) INTO allocated FROM tw_identity.attachment_destinations
 WHERE org_id=p_org AND mode='talaworks_managed';
 IF allocated>allowance THEN RAISE EXCEPTION 'Managed organization file allocation exceeds paid allowance' USING errcode='23514'; END IF;
 IF EXISTS(SELECT FROM tw_identity.attachment_destinations d
   WHERE d.org_id=p_org AND d.mode='talaworks_managed'
    AND (tw_identity.destination_charged_bytes(d.id) BETWEEN 0 AND d.quota_bytes) IS NOT TRUE)
 THEN RAISE EXCEPTION 'Managed destination exceeds its assignment' USING errcode='23514'; END IF;
END $allocation$;
REVOKE ALL ON FUNCTION tw_identity.require_paid_file_allocation_v3(uuid,integer,uuid)
 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;

CREATE TABLE tw_billing_private.storage_reductions_v1(
 case_id uuid PRIMARY KEY,org_id uuid NOT NULL,group_id uuid NOT NULL,destination_id uuid NOT NULL,
 allowance bigint NOT NULL,prior_bytes bigint NOT NULL,new_bytes bigint NOT NULL,
 charged_bytes bigint NOT NULL,recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(new_bytes>0 AND prior_bytes>new_bytes AND charged_bytes BETWEEN 0 AND new_bytes)
);
ALTER TABLE tw_billing_private.storage_reductions_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tw_billing_private.storage_reductions_v1 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
CREATE TRIGGER keep_storage_reductions BEFORE UPDATE OR DELETE ON tw_billing_private.storage_reductions_v1
 FOR EACH ROW EXECUTE FUNCTION tw_billing_private.deny_invoice_history_change();

-- A reviewed, exact reduction can be one of several needed for recovery.
-- Never reduce more than the current excess. Keep reservations and bindings intact.
CREATE FUNCTION tw_billing_private.reduce_managed_overage_v1(
 p_org uuid,p_group uuid,p_destination uuid,p_case uuid,p_allowance bigint,p_before bigint,p_after bigint)
RETURNS numeric LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $reduce$
DECLARE base_gb integer; allowance bigint; allocated numeric; charged numeric; budget bigint;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres'
 THEN RAISE EXCEPTION 'Storage administrator required' USING errcode='42501'; END IF;
 IF p_case IS NULL OR (p_after>0 AND p_after<p_before AND p_allowance>0) IS NOT TRUE
 THEN RAISE EXCEPTION 'Invalid allocation reduction' USING errcode='22023'; END IF;
 PERFORM 1 FROM tw_identity.organizations WHERE id=p_org AND status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Organization unavailable' USING errcode='42501'; END IF;
 PERFORM 1 FROM tw_identity.groups WHERE id=p_group AND org_id=p_org AND status IN ('active','paused') FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Group unavailable' USING errcode='42501'; END IF;
 SELECT additional_gb INTO base_gb FROM tw_identity.organization_database_quota_v1
   WHERE org_id=p_org AND enforcement_enabled AND policy_mode='files' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'File quota enrollment required' USING errcode='42501'; END IF;
 SELECT z.max_held_bytes INTO budget FROM tw_identity.attachment_destinations d
   JOIN tw_identity.storage_destination_budget_v2 z ON z.destination_id=d.id
   WHERE d.id=p_destination AND d.org_id=p_org AND d.group_id=p_group AND d.mode='talaworks_managed'
    AND d.enabled=false AND d.quota_bytes=p_before FOR UPDATE OF d,z NOWAIT;
 IF NOT FOUND OR EXISTS(SELECT FROM tw_identity.storage_attempts_v2 WHERE destination_id=p_destination)
 THEN RAISE EXCEPTION 'Destination changed or busy' USING errcode='40001'; END IF;
 allowance:=tw_billing_private.paid_managed_bytes_v3(p_org,base_gb);
 IF allowance IS DISTINCT FROM p_allowance THEN RAISE EXCEPTION 'Allowance changed' USING errcode='40001'; END IF;
 SELECT sum(quota_bytes) INTO STRICT allocated FROM tw_identity.attachment_destinations
   WHERE org_id=p_org AND mode='talaworks_managed';
 charged:=tw_identity.destination_charged_bytes(p_destination);
 IF (allocated-allowance>=p_before-p_after AND charged BETWEEN 0 AND p_after AND budget BETWEEN 1 AND p_after) IS NOT TRUE
 THEN RAISE EXCEPTION 'Reduction exceeds unused recoverable space' USING errcode='23514'; END IF;
 INSERT INTO tw_billing_private.storage_reductions_v1
  (case_id,org_id,group_id,destination_id,allowance,prior_bytes,new_bytes,charged_bytes)
 VALUES(p_case,p_org,p_group,p_destination,allowance,p_before,p_after,charged);
 UPDATE tw_identity.attachment_destinations SET quota_bytes=p_after
 WHERE id=p_destination AND org_id=p_org AND group_id=p_group AND quota_bytes=p_before AND NOT enabled;
 IF NOT FOUND THEN RAISE EXCEPTION 'Destination changed' USING errcode='40001'; END IF;
 RETURN allocated-allowance-(p_before-p_after);
END $reduce$;
REVOKE ALL ON FUNCTION tw_billing_private.reduce_managed_overage_v1(uuid,uuid,uuid,uuid,bigint,bigint,bigint)
 FROM PUBLIC,anon,authenticated,service_role,tw_annual_monitor;
COMMIT;
