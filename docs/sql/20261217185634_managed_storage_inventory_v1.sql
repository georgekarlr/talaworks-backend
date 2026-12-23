CREATE FUNCTION tw_identity.managed_storage_inventory_v1()
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $inventory$
WITH allowances AS MATERIALIZED (
 SELECT q.org_id,tw_billing_private.paid_managed_bytes_v3(q.org_id,q.additional_gb) AS allowance
 FROM tw_identity.organization_database_quota_v1 q
 WHERE q.enforcement_enabled AND q.policy_mode='files'
), totals AS (
 SELECT org_id,sum(quota_bytes) AS allocated
 FROM tw_identity.attachment_destinations
 WHERE mode='talaworks_managed' GROUP BY org_id
)
SELECT coalesce(jsonb_agg(jsonb_build_object(
 'orgId',g.org_id,'prefix','org-'||g.org_id::text||'/','groupId',g.id,'destinationId',d.id,
 'allowanceBytes',a.allowance::text,'allocatedBytes',coalesce(t.allocated,0)::text,
 'quotaBytes',d.quota_bytes::text,'fingerprint',b.fingerprint
) ORDER BY g.org_id,g.id,d.id),'[]'::jsonb) AS groups
FROM tw_identity.groups g
JOIN tw_identity.organizations o ON o.id=g.org_id AND o.status='active'
LEFT JOIN allowances a ON a.org_id=g.org_id
LEFT JOIN totals t ON t.org_id=g.org_id
LEFT JOIN tw_identity.attachment_destinations d
 ON d.org_id=g.org_id AND d.group_id=g.id AND d.mode='talaworks_managed'
LEFT JOIN tw_identity.managed_destination_bindings b ON b.destination_id=d.id AND b.provider='b2_native_v4'
WHERE g.status='active';
$inventory$;
REVOKE ALL ON FUNCTION tw_identity.managed_storage_inventory_v1() FROM PUBLIC,anon,authenticated,service_role;
DO $access$
BEGIN
 IF EXISTS (
  SELECT 1 FROM pg_catalog.pg_proc p,
   LATERAL pg_catalog.aclexplode(coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
  WHERE p.oid='tw_identity.managed_storage_inventory_v1()'::regprocedure AND a.grantee<>p.proowner
 ) OR jsonb_typeof(tw_identity.managed_storage_inventory_v1()) IS DISTINCT FROM 'array'
 THEN RAISE EXCEPTION 'Managed inventory failed private access or result check';
 END IF;
END
$access$;
