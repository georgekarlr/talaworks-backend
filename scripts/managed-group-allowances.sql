-- Requires the private managed_storage_inventory_v1 Supabase migration.
-- Read-only snapshot for planning. Admission rechecks the current allowance.
SELECT tw_identity.managed_storage_inventory_v1() AS groups;
