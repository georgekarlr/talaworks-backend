-- Prepare only disabled, unverified managed destinations. File services must
-- be off. Data-only intake, processing and attachment planning may continue.
-- This migration neither enrolls organizations nor registers any destinations.
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';

CREATE FUNCTION tw_identity.stage_managed_group_v1(p_org uuid, p_group uuid, p_destination uuid, p_account text, p_bucket text, p_quota_bytes bigint, p_attempts integer, p_held_bytes bigint, p_global_attempts integer, p_global_bytes bigint)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE budget tw_identity.storage_attempt_budget_v2%rowtype; allowance bigint; allocated numeric; fingerprint_value text;
BEGIN
 IF current_user<>'postgres' OR session_user<>'postgres' THEN RAISE EXCEPTION 'Storage administrator required' USING errcode='42501';END IF;
 IF p_org IS NULL OR p_group IS NULL OR p_destination IS NULL OR p_account IS NULL OR length(p_account)>512 OR p_account!~'^[a-zA-Z0-9._-]+$'
 OR p_bucket IS NULL OR length(p_bucket)>512 OR p_bucket!~'^[a-zA-Z0-9._-]+$'
 OR p_quota_bytes IS NULL OR p_quota_bytes NOT BETWEEN 1 AND 9007199254740991
 OR p_attempts IS NULL OR p_attempts NOT BETWEEN 1 AND 1024 OR p_held_bytes IS NULL OR p_held_bytes NOT BETWEEN 1 AND 10737418240
 OR p_global_attempts IS NULL OR p_global_attempts NOT BETWEEN 1 AND 1024 OR p_global_bytes IS NULL OR p_global_bytes NOT BETWEEN 1 AND 10737418240
 OR p_attempts>p_global_attempts OR p_held_bytes>p_global_bytes OR p_held_bytes>p_quota_bytes
 THEN RAISE EXCEPTION 'Invalid destination registration' USING errcode='22023';END IF;
 LOCK TABLE tw_identity.data_intake_gate IN SHARE MODE;
 IF (SELECT count(*) FROM tw_identity.data_intake_gate)<>1
 OR EXISTS(SELECT 1 FROM tw_identity.data_intake_gate g CROSS JOIN LATERAL jsonb_each(to_jsonb(g)) j WHERE j.key~'enabled$' AND j.key NOT IN ('enabled','processing_enabled','attachment_planning_enabled') AND j.value IS DISTINCT FROM 'false'::jsonb)
 OR EXISTS(SELECT 1 FROM tw_attachment_http_private.registry WHERE enabled)
 OR pg_has_role('authenticator','tw_attachment_http_transfer','MEMBER')
 OR pg_has_role('authenticator','tw_attachment_http_cleanup','MEMBER')
 OR EXISTS(SELECT 1 FROM tw_identity.storage_retained_capacity_v2 WHERE enabled)
 THEN RAISE EXCEPTION 'File services must be inactive' USING errcode='42501';END IF;
 LOCK TABLE tw_identity.storage_attempt_budget_v2 IN SHARE ROW EXCLUSIVE MODE;
 PERFORM 1 FROM tw_identity.organizations o WHERE o.id=p_org AND o.status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Organization unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.groups g WHERE g.org_id=p_org AND g.id=p_group AND g.status='active' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Group unavailable' USING errcode='42501';END IF;
 PERFORM 1 FROM tw_identity.organization_database_quota_v1 q
 WHERE q.org_id=p_org AND (NOT q.enforcement_enabled OR q.policy_mode='files') FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Incompatible database policy' USING errcode='42501'; END IF;
 SELECT tw_billing_private.paid_managed_bytes_v3(p_org,q.additional_gb) INTO allowance
 FROM tw_identity.organization_database_quota_v1 q WHERE q.org_id=p_org;
 IF allowance IS NULL THEN RAISE EXCEPTION 'Current paid allowance required' USING errcode='42501'; END IF;
 IF EXISTS(SELECT 1 FROM tw_identity.attachment_destinations WHERE org_id=p_org AND group_id=p_group)
 THEN RAISE EXCEPTION 'Group already configured' USING errcode='23505'; END IF;
 SELECT coalesce(sum(quota_bytes),0) INTO allocated FROM tw_identity.attachment_destinations
 WHERE org_id=p_org AND mode='talaworks_managed';
 IF allocated+p_quota_bytes>allowance THEN RAISE EXCEPTION 'Insufficient unallocated storage' USING errcode='23514'; END IF;
 -- Match destinationFingerprint. IDs above exclude JSON punctuation and whitespace.
 fingerprint_value:=encode(sha256(convert_to(
   '["b2-native-v4-managed","'||p_destination::text||'","'||p_account||'","'||p_bucket||
   '","org-'||p_org::text||'/'||p_destination::text||'/"]','UTF8')),'hex');
 SELECT * INTO budget FROM tw_identity.storage_attempt_budget_v2 WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN
  INSERT INTO tw_identity.storage_attempt_budget_v2(singleton,max_held_attempts,max_held_bytes) VALUES(true,p_global_attempts,p_global_bytes);
 ELSIF budget.max_held_attempts<>p_global_attempts OR budget.max_held_bytes<>p_global_bytes THEN
  RAISE EXCEPTION 'Existing application budget differs; do not replace' USING errcode='23514';
 END IF;
 -- Insert only. Existing scope, history and credentials are never replaced.
 INSERT INTO tw_identity.attachment_destinations(id,org_id,group_id,mode,label,quota_bytes,enabled,verified_at)
 VALUES(p_destination,p_org,p_group,'talaworks_managed','TalaWorks Storage',p_quota_bytes,false,NULL);
 INSERT INTO tw_identity.managed_destination_bindings(destination_id,provider,fingerprint)
 VALUES(p_destination,'b2_native_v4',fingerprint_value);
 INSERT INTO tw_identity.storage_destination_budget_v2(destination_id,max_held_attempts,max_held_bytes) VALUES(p_destination,p_attempts,p_held_bytes);
END $function$;
REVOKE ALL ON FUNCTION tw_identity.stage_managed_group_v1(uuid,uuid,uuid,text,text,bigint,integer,bigint,integer,bigint)
 FROM PUBLIC,anon,authenticated,service_role;

-- Counts and logical bytes only. No bucket, path, binding or file identifiers.
CREATE FUNCTION tw_identity.owner_managed_files_v1(p_org uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $owner$
DECLARE who uuid:=tw_identity.actor(); result jsonb;
BEGIN
 IF NOT EXISTS(SELECT FROM tw_identity.organizations o JOIN tw_identity.memberships m
   ON m.org_id=o.id AND m.principal_id=o.owner_id
   WHERE o.id=p_org AND o.status='active' AND o.owner_id=who AND m.status='active')
 THEN RAISE EXCEPTION 'Owner required' USING errcode='42501'; END IF;
 WITH managed AS MATERIALIZED (
  SELECT d.id,d.group_id,d.quota_bytes,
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
    count(*) FILTER(WHERE g.status='active' AND d.verified) verified
  FROM tw_identity.groups g LEFT JOIN (
   SELECT group_id,true AS assigned,bool_or(verified) AS verified FROM managed GROUP BY group_id
  ) d ON d.group_id=g.id WHERE g.org_id=p_org
 )
 SELECT jsonb_build_object('organizationId',p_org,'limitBytes',t.file_bytes,
  'allocatedBytes',s.allocated,'chargedBytes',s.charged,
  'activeGroups',g.active,'pausedGroups',g.paused,'assignedGroups',g.assigned,'verifiedGroups',g.verified,
  'filePolicy',coalesce(q.enforcement_enabled AND q.policy_mode='files',false))
 INTO STRICT result FROM totals s CROSS JOIN group_counts g
 LEFT JOIN tw_billing_private.annual_term_v1(p_org) t ON true
 LEFT JOIN tw_identity.organization_database_quota_v1 q ON q.org_id=p_org;
 RETURN result;
END $owner$;
REVOKE ALL ON FUNCTION tw_identity.owner_managed_files_v1(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION tw_identity.org_detail(p_org uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a uuid:=tw_identity.actor(); o jsonb; owns boolean; creates boolean;
begin
 o:=tw_identity.org_projection(p_org,a); owns:=(o->>'ownerPrincipalId')=a::text;
 select can_create_groups into creates from tw_identity.memberships where org_id=p_org and principal_id=a;
 return jsonb_build_object('organization',o,'permissions',jsonb_build_object('isActiveOwner',owns,'canManageOrgSettings',owns,'canManageDirectory',owns,'canCreateGroups',owns or creates,'canManageRetentionFloor',owns))
 || CASE WHEN owns AND o->>'status'='active' AND EXISTS(SELECT 1 FROM tw_identity.memberships m WHERE m.org_id=p_org AND m.principal_id=a AND m.status='active')
 THEN jsonb_build_object('databaseCapacity',tw_identity.organization_database_capacity_v1(p_org),
   'managedFiles',tw_identity.owner_managed_files_v1(p_org)) ELSE '{}'::jsonb END;
end $function$;
