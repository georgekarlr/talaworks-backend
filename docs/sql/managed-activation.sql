-- Explicit initial activation after a previously recorded provider check.
-- Neither operation changes the file service gates or the group's lifecycle.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

CREATE FUNCTION tw_identity.activate_managed_group_v1(p_org uuid,p_group uuid,p_destination uuid,p_before jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' SET timezone='UTC' AS $activate$
DECLARE verified timestamptz; snapshot jsonb;
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' THEN
  RAISE EXCEPTION 'Storage administrator required' USING errcode='42501'; END IF;
 -- This acquires the organization, group, quota and destination locks, checks
 -- that file services are closed, and rejects prior reservations and attempts.
 snapshot:=tw_identity.managed_preflight_v1(p_org,p_group,p_destination,p_before,false);
 SELECT verified_at INTO verified FROM tw_identity.attachment_destinations
 WHERE id=p_destination AND group_id=p_group AND org_id=p_org AND mode='talaworks_managed' AND NOT enabled;
 IF verified IS NULL OR verified>clock_timestamp() THEN
  RAISE EXCEPTION 'Prior recorded verification required' USING errcode='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM tw_identity.storage_destination_budget_v2 d
   JOIN tw_identity.storage_attempt_budget_v2 a ON a.singleton
   WHERE d.destination_id=p_destination AND d.max_held_attempts<=a.max_held_attempts AND d.max_held_bytes<=a.max_held_bytes
   FOR SHARE OF a)
 THEN RAISE EXCEPTION 'Transfer budget unavailable' USING errcode='42501'; END IF;
 -- First call returns the snapshot only. The operator tool repeats the B2
 -- check outside the transaction before submitting the original snapshot.
 IF p_before IS NULL THEN RETURN snapshot; END IF;
 IF snapshot IS DISTINCT FROM '{"enabled":false,"recorded":false}'::jsonb
 THEN RAISE EXCEPTION 'Destination changed' USING errcode='40001'; END IF;
 UPDATE tw_identity.attachment_destinations SET enabled=true,verified_at=clock_timestamp()
 WHERE id=p_destination AND org_id=p_org AND group_id=p_group AND mode='talaworks_managed'
  AND NOT enabled AND verified_at=verified;
 IF NOT FOUND THEN RAISE EXCEPTION 'Destination changed' USING errcode='40001'; END IF;
 RETURN jsonb_build_object('enabled',true,'recorded',true);
END $activate$;

-- An administrator can suspend the exact binding even after a lapse.
-- Preserve the assignment, provider binding, reservations and stored objects.
CREATE FUNCTION tw_identity.suspend_managed_group_v1(p_org uuid,p_group uuid,p_destination uuid)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $suspend$
BEGIN
 IF session_user<>'postgres' OR current_user<>'postgres' THEN
  RAISE EXCEPTION 'Storage administrator required' USING errcode='42501'; END IF;
 PERFORM 1 FROM tw_identity.organizations WHERE id=p_org FOR UPDATE;
 PERFORM 1 FROM tw_identity.groups WHERE id=p_group AND org_id=p_org FOR UPDATE;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 WHERE org_id=p_org FOR UPDATE;
 UPDATE tw_identity.attachment_destinations SET enabled=false
 WHERE id=p_destination AND org_id=p_org AND group_id=p_group AND mode='talaworks_managed' AND enabled;
 IF NOT FOUND AND NOT EXISTS(SELECT FROM tw_identity.attachment_destinations
  WHERE id=p_destination AND org_id=p_org AND group_id=p_group AND mode='talaworks_managed' AND NOT enabled)
 THEN RAISE EXCEPTION 'Managed destination unavailable' USING errcode='42501'; END IF;
END $suspend$;
REVOKE ALL ON FUNCTION tw_identity.activate_managed_group_v1(uuid,uuid,uuid,jsonb),
 tw_identity.suspend_managed_group_v1(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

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
 ), per_group AS MATERIALIZED (
  SELECT group_id,true AS assigned,bool_or(checked) AS checked,bool_or(verified) AS verified,
   sum(quota_bytes)::text AS allocated,sum(charged)::text AS charged FROM managed GROUP BY group_id
 ), visible AS (
  -- Match the group directory's membership and ownership checks. Keep the
  -- organization-wide totals independent of this bounded list.
  SELECT g.id,g.name,g.status,d.allocated,d.charged,
   CASE WHEN d.verified THEN 'activated' WHEN d.checked THEN 'checked'
    WHEN d.assigned THEN 'assigned' ELSE 'unassigned' END AS stage
  FROM tw_identity.groups g
  JOIN tw_identity.group_grants r ON r.org_id=g.org_id AND r.group_id=g.id AND r.principal_id=who
  LEFT JOIN per_group d ON d.group_id=g.id
  WHERE g.org_id=p_org AND g.status IN ('active','paused')
    AND (r.preset='Owner')=(g.owner_id=who) AND tw_billing_private.access_v1(p_org,who)='active'
  ORDER BY g.id LIMIT 200
 ), directory AS (
  SELECT jsonb_agg(jsonb_build_object('groupId',id,'name',name,'status',status,'stage',stage,
   'allocatedBytes',coalesce(allocated,'0'),'chargedBytes',coalesce(charged,'0'))
   ORDER BY name,id) AS items FROM visible
 ), group_counts AS (
  SELECT count(*) FILTER(WHERE g.status='active') active,
    count(*) FILTER(WHERE g.status='paused') paused,
    count(*) FILTER(WHERE g.status='active' AND d.assigned) assigned,
    count(*) FILTER(WHERE g.status='active' AND d.checked) checked,
    count(*) FILTER(WHERE g.status='active' AND d.verified) verified
  FROM tw_identity.groups g LEFT JOIN per_group d ON d.group_id=g.id WHERE g.org_id=p_org
 )
 SELECT jsonb_build_object('organizationId',p_org,'limitBytes',t.file_bytes,
  'allocatedBytes',s.allocated,'chargedBytes',s.charged,
  'activeGroups',g.active,'pausedGroups',g.paused,'assignedGroups',g.assigned,'verifiedGroups',g.verified,
  'filePolicy',coalesce(q.enforcement_enabled AND q.policy_mode='files',false)) || CASE WHEN g.checked>0 THEN jsonb_build_object('checkedGroups',g.checked) ELSE '{}'::jsonb END
  || CASE WHEN v.items IS NOT NULL THEN jsonb_build_object('groups',v.items) ELSE '{}'::jsonb END
 INTO STRICT result FROM totals s CROSS JOIN group_counts g CROSS JOIN directory v
 LEFT JOIN tw_billing_private.annual_term_v1(p_org) t ON true
 LEFT JOIN tw_identity.organization_database_quota_v1 q ON q.org_id=p_org;
 RETURN result;
END $owner$;
