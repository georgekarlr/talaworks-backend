-- Operator-only check for a new, unused destination. A check never enables it.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

CREATE FUNCTION tw_identity.managed_preflight_v1(p_org uuid,p_group uuid,p_destination uuid,
 p_before jsonb DEFAULT NULL,p_record boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $check$
DECLARE snapshot jsonb; observed timestamptz; now_at timestamptz; allowance bigint; base_gb integer;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' OR p_record IS NULL OR (p_record AND p_before IS NULL)
 THEN RAISE EXCEPTION 'Storage administrator and completed check required' USING errcode='42501'; END IF;
 -- Take locks in staging order. Never hold a transaction over provider I/O.
 LOCK TABLE tw_identity.data_intake_gate IN SHARE MODE;
 IF (SELECT count(*) FROM tw_identity.data_intake_gate)<>1
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j
  WHERE j.key~'enabled$' AND j.key NOT IN ('enabled','processing_enabled','attachment_planning_enabled') AND j.value IS DISTINCT FROM 'false'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE enabled)
 OR pg_has_role('authenticator','tw_attachment_http_transfer','MEMBER')
 OR pg_has_role('authenticator','tw_attachment_http_cleanup','MEMBER')
 OR EXISTS(SELECT 1 FROM tw_identity.storage_retained_capacity_v2 WHERE enabled)
 THEN RAISE EXCEPTION 'File services must be inactive' USING errcode='42501'; END IF;
 PERFORM 1 FROM tw_identity.organizations WHERE id=p_org AND status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Organization unavailable' USING errcode='42501'; END IF;
 PERFORM 1 FROM tw_identity.groups WHERE id=p_group AND org_id=p_org AND status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Group unavailable' USING errcode='42501'; END IF;
 SELECT q.additional_gb INTO base_gb FROM tw_identity.organization_database_quota_v1 q
 WHERE q.org_id=p_org AND q.enforcement_enabled AND q.policy_mode='files' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'File quota enrollment required' USING errcode='42501'; END IF;
 SELECT jsonb_build_object('orgId',p_org,'groupId',p_group,'destinationId',p_destination,
   'fingerprint',b.fingerprint,'quota',d.quota_bytes::text,'revision',d.xmin::text)
 INTO snapshot FROM tw_identity.attachment_destinations d
 JOIN tw_identity.managed_destination_bindings b ON b.destination_id=d.id AND b.provider='b2_native_v4'
 JOIN tw_identity.storage_destination_budget_v2 z ON z.destination_id=d.id
 WHERE d.id=p_destination AND d.org_id=p_org AND d.group_id=p_group AND d.mode='talaworks_managed'
   AND NOT d.enabled AND z.max_held_bytes<=d.quota_bytes FOR UPDATE OF d,b,z;
 IF NOT FOUND OR EXISTS(SELECT FROM tw_identity.attachment_reservations WHERE destination_id=p_destination)
   OR EXISTS(SELECT FROM tw_identity.approval_output_reservations WHERE destination_id=p_destination)
   OR EXISTS(SELECT FROM tw_identity.storage_attempts_v2 WHERE destination_id=p_destination)
 THEN RAISE EXCEPTION 'Unused disabled destination required' USING errcode='42501'; END IF;
 allowance:=tw_billing_private.paid_managed_bytes_v3(p_org,base_gb);
 IF allowance IS NULL OR (SELECT sum(quota_bytes) FROM tw_identity.attachment_destinations
  WHERE org_id=p_org AND mode='talaworks_managed')>allowance
 THEN RAISE EXCEPTION 'Insufficient active allowance' USING errcode='42501'; END IF;
 snapshot:=snapshot||jsonb_build_object('allowance',allowance::text);
 now_at:=clock_timestamp();
 IF p_before IS NULL THEN RETURN snapshot||jsonb_build_object('observedAt',now_at); END IF;
 observed:=(p_before->>'observedAt')::timestamptz;
 IF snapshot IS DISTINCT FROM (p_before-'observedAt') OR observed IS NULL OR observed>now_at OR observed<now_at-interval '90 seconds'
 THEN RAISE EXCEPTION 'Stale destination check' USING errcode='40001'; END IF;
 IF p_record THEN
  UPDATE tw_identity.attachment_destinations SET verified_at=now_at
   WHERE id=p_destination AND org_id=p_org AND group_id=p_group AND NOT enabled;
  IF NOT FOUND THEN RAISE EXCEPTION 'Destination changed' USING errcode='40001'; END IF;
 END IF;
 RETURN jsonb_build_object('recorded',p_record,'enabled',false);
END $check$;
REVOKE ALL ON FUNCTION tw_identity.managed_preflight_v1(uuid,uuid,uuid,jsonb,boolean)
 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION tw_identity.owner_managed_files_v1(p_org uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $owner$
DECLARE who uuid:=tw_identity.actor(); result jsonb;
BEGIN
 IF NOT EXISTS(SELECT FROM tw_identity.organizations o JOIN tw_identity.memberships m
   ON m.org_id=o.id AND m.principal_id=o.owner_id
   WHERE o.id=p_org AND o.status='active' AND o.owner_id=who AND m.status='active')
 THEN RAISE EXCEPTION 'Owner required' USING errcode='42501'; END IF;
 WITH managed AS MATERIALIZED (
  SELECT d.id,d.group_id,d.quota_bytes,
   (d.verified_at IS NOT NULL AND b.destination_id IS NOT NULL AND z.destination_id IS NOT NULL) AS checked,
   (d.enabled AND d.verified_at IS NOT NULL AND b.destination_id IS NOT NULL
    AND z.destination_id IS NOT NULL) AS verified,
   tw_identity.destination_charged_bytes(d.id) AS charged
  FROM tw_identity.attachment_destinations d
  LEFT JOIN tw_identity.managed_destination_bindings b ON b.destination_id=d.id AND b.provider='b2_native_v4'
  LEFT JOIN tw_identity.storage_destination_budget_v2 z ON z.destination_id=d.id
  WHERE d.org_id=p_org AND d.mode='talaworks_managed'
 ), totals AS (
  SELECT coalesce(sum(quota_bytes),0)::text allocated,coalesce(sum(charged),0)::text charged FROM managed
 ), group_counts AS (
  SELECT count(*) FILTER(WHERE g.status='active') active,
    count(*) FILTER(WHERE g.status='paused') paused,
    count(*) FILTER(WHERE g.status='active' AND d.assigned) assigned,
    count(*) FILTER(WHERE g.status='active' AND d.checked) checked,
    count(*) FILTER(WHERE g.status='active' AND d.verified) verified
  FROM tw_identity.groups g LEFT JOIN (
   SELECT group_id,true AS assigned,bool_or(checked) AS checked,bool_or(verified) AS verified FROM managed GROUP BY group_id
  ) d ON d.group_id=g.id WHERE g.org_id=p_org
 )
 SELECT jsonb_build_object('organizationId',p_org,'limitBytes',t.file_bytes,
  'allocatedBytes',s.allocated,'chargedBytes',s.charged,
  'activeGroups',g.active,'pausedGroups',g.paused,'assignedGroups',g.assigned,'verifiedGroups',g.verified,
  'filePolicy',coalesce(q.enforcement_enabled AND q.policy_mode='files',false)) || CASE WHEN g.checked>0 THEN jsonb_build_object('checkedGroups',g.checked) ELSE '{}'::jsonb END
 INTO STRICT result FROM totals s CROSS JOIN group_counts g
 LEFT JOIN tw_billing_private.annual_term_v1(p_org) t ON true
 LEFT JOIN tw_identity.organization_database_quota_v1 q ON q.org_id=p_org;
 RETURN result;
END $owner$;
