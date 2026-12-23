-- Administrator diagnostic for managed single-file intake and submitted downloads.
-- Counts and fixed labels only. No keys, tenant identifiers or activation decision.
WITH organizations AS MATERIALIZED (
 SELECT o.id, q.enforcement_enabled AND q.policy_mode='files' AS enrolled,
  tw_billing_private.paid_managed_bytes_v3(o.id,q.additional_gb) AS allowance,
  (SELECT coalesce(sum(d.quota_bytes),0) FROM tw_identity.attachment_destinations d
   WHERE d.org_id=o.id AND d.mode='talaworks_managed') AS allocated
 FROM tw_identity.organizations o
 LEFT JOIN tw_identity.organization_database_quota_v1 q ON q.org_id=o.id
 WHERE o.status='active'
), groups_in_scope AS (
 SELECT g.id,g.org_id,g.status,o.enrolled,o.allowance,o.allocated
 FROM organizations o JOIN tw_identity.groups g ON g.org_id=o.id
 WHERE g.status IN ('active','paused')
), destinations AS (
 SELECT d.id,d.org_id,d.group_id,g.status,d.verified_at,
  (g.enrolled AND g.allowance>=g.allocated AND d.enabled
   AND d.verified_at<=statement_timestamp() AND b.provider='b2_native_v4'
   AND z.max_held_bytes BETWEEN 1 AND least(d.quota_bytes,a.max_held_bytes)
   AND z.max_held_attempts BETWEEN 1 AND a.max_held_attempts AND a.singleton) AS budgeted
 FROM groups_in_scope g JOIN tw_identity.attachment_destinations d
  ON d.org_id=g.org_id AND d.group_id=g.id AND d.mode='talaworks_managed'
 LEFT JOIN tw_identity.managed_destination_bindings b ON b.destination_id=d.id
 LEFT JOIN tw_identity.storage_destination_budget_v2 z ON z.destination_id=d.id
 LEFT JOIN tw_identity.storage_attempt_budget_v2 a ON a.singleton
), published AS (
 SELECT d.status FROM destinations d
 JOIN tw_identity.group_attachment_plans p ON p.org_id=d.org_id AND p.group_id=d.group_id
  AND p.mode='talaworks_managed' AND p.destination_id=d.id
 JOIN tw_identity.attachment_rule_versions r ON r.org_id=p.org_id AND r.group_id=p.group_id
  AND r.mode=p.mode AND r.destination_id=p.destination_id AND r.slots=p.slots
 WHERE d.budgeted AND jsonb_array_length(p.slots)>0
  AND r.rule_version=(SELECT max(v.version) FROM tw_identity.intake_rule_versions v
   WHERE v.org_id=p.org_id AND v.group_id=p.group_id)
), required_rpc AS (
 SELECT 'tw_user_storage_'||suffix AS name FROM unnest(ARRAY[
  'resolve_scope','file_control','file_open','file_form','file_create','file_command',
  'reserve','claim_v2','spend_v2','observe_single_v2','unknown_single_v2',
  'publish_single_v2','receipt_v2','read_target'
 ]) suffix
), rpc AS (
 SELECT name,to_regprocedure('public.'||name||'(text,text)') AS fn FROM required_rpc
), gates AS (
 SELECT to_jsonb(g) AS flags FROM tw_identity.data_intake_gate g WHERE g.singleton
)
SELECT jsonb_build_object(
 'bucketConfigured',EXISTS(SELECT FROM tw_attachment_http_private.managed_bucket_v1 WHERE singleton),
 'activeOrganizations',(SELECT count(*) FROM organizations),
 'organizationsWithAllowance',(SELECT count(*) FROM organizations WHERE allowance>0),
 'fileQuotaEnrollments',(SELECT count(*) FROM organizations WHERE enrolled),
 'pausedGroups',(SELECT count(*) FROM groups_in_scope WHERE status='paused'),
 'activeGroups',(SELECT count(*) FROM groups_in_scope WHERE status='active'),
 'activeGroupsWithAllowance',(SELECT count(*) FROM groups_in_scope WHERE status='active' AND allowance>0),
 'managedDestinations',(SELECT count(*) FROM destinations),
 'verifiedDestinations',(SELECT count(*) FROM destinations WHERE verified_at<=statement_timestamp()),
 'activeBudgetedDestinations',(SELECT count(*) FROM destinations WHERE budgeted AND status='active'),
 'pausedBudgetedDestinations',(SELECT count(*) FROM destinations WHERE budgeted AND status='paused'),
 'activePublishedPlans',(SELECT count(*) FROM published WHERE status='active'),
 'pausedPublishedPlans',(SELECT count(*) FROM published WHERE status='paused'),
 'retainedCapacityReady',tw_identity.storage_retained_capacity_ready_v2(NULL),
 'managedCleanupSwitches',EXISTS(SELECT FROM gates WHERE flags @>
  '{"attachment_cleanup_enabled":true,"managed_cleanup_worker_enabled":true}'::jsonb),
 'proofKeyPresent',EXISTS(SELECT FROM tw_attachment_http_private.user_storage_proof_key WHERE singleton),
 'requiredSignedCalls',(SELECT count(*) FROM rpc),
 'missingSignedCalls',(SELECT count(*) FROM rpc WHERE fn IS NULL),
 'authenticatedSignedCalls',(SELECT count(*) FROM rpc WHERE has_function_privilege('authenticated',fn,'EXECUTE')),
 'unexpectedAccess',(SELECT count(*) FROM rpc WHERE has_function_privilege('anon',fn,'EXECUTE')
  OR has_function_privilege('service_role',fn,'EXECUTE')),
 'closedOrMissingGates',ARRAY(SELECT flag FROM unnest(ARRAY[
  'enabled','processing_enabled','attachment_planning_enabled','file_lifecycle_enabled',
  'attachment_reservations_enabled','attachment_transfers_enabled','attachment_downloads_enabled',
  'attachment_pages_enabled','draft_attachment_pages_enabled'
 ]) flag WHERE NOT EXISTS(SELECT FROM gates WHERE flags->flag='true'::jsonb) ORDER BY flag)
) AS report;
