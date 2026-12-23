-- Private operator input to plan-managed-groups.ts --central. No provider keys.
-- An unconfigured installation returns no row, distinct from an empty inventory.
SELECT jsonb_build_object(
 'accountId',b.account_id,
 'bucketId',b.bucket_id,
 'groups',tw_identity.managed_storage_inventory_v1()
) AS inventory
FROM tw_attachment_http_private.managed_bucket_v1 b
WHERE b.singleton;
