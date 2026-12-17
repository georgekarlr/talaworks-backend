-- Run as the storage administrator. Read-only snapshot for planning,
-- never an authorization result. Include disabled allocations in the sum.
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
 'orgId',g.org_id,'groupId',g.id,'destinationId',d.id,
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
