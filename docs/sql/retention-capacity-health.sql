-- Authorized operator snapshot. Group assignments include charged reservations.
-- The owner ledger consumes separate space until removal is confirmed.
WITH charges AS (
 SELECT destination_id,expected_bytes,'applicant' AS kind
 FROM tw_identity.attachment_reservations WHERE released_at IS NULL
 UNION ALL
 SELECT destination_id,expected_bytes,'output'
 FROM tw_identity.approval_output_reservations WHERE released_at IS NULL
), totals AS (
 SELECT destination_id,sum(expected_bytes) AS charged,
  count(*) FILTER (WHERE kind='applicant') AS applicants,
  count(*) FILTER (WHERE kind='output') AS outputs
 FROM charges GROUP BY destination_id
), destinations AS MATERIALIZED (
 SELECT d.id,d.org_id,d.quota_bytes,coalesce(t.charged,0) AS charged,t.applicants,t.outputs,
  p.destination_id IS NOT NULL AS pooled,z.max_held_bytes,
  tw_identity.destination_charged_bytes(d.id) AS reported
 FROM tw_identity.attachment_destinations d
 LEFT JOIN totals t ON t.destination_id=d.id
 LEFT JOIN tw_identity.group_pool_v1 p ON p.destination_id=d.id
 LEFT JOIN tw_identity.storage_destination_budget_v2 z ON z.destination_id=d.id
 WHERE d.mode='talaworks_managed'
), owner_usage AS (
 SELECT org_id,sum(bytes) AS held FROM tw_attachment_http_private.owner_files_v1
 WHERE state<>'removed' GROUP BY org_id
), accounts AS MATERIALIZED (
 SELECT coalesce(o.held,0) AS owner_bytes,
  tw_billing_private.paid_managed_bytes_v3(coalesce(g.org_id,o.org_id),q.additional_gb) AS allowance,
  tw_identity.pool_remaining_v1(coalesce(g.org_id,o.org_id)) AS remaining,
  coalesce(g.allocated,0)+coalesce(o.held,0) AS allocated
 FROM (SELECT org_id,sum(quota_bytes) AS allocated FROM destinations GROUP BY org_id) g
 FULL JOIN owner_usage o USING(org_id)
 LEFT JOIN tw_identity.organization_database_quota_v1 q ON q.org_id=coalesce(g.org_id,o.org_id)
), due AS MATERIALIZED (
 SELECT tw_identity.retention_target_ready_v1(r.id) AS ready
 FROM tw_identity.rejected_retention_v1 p
 JOIN tw_identity.attachment_reservations r ON r.org_id=p.org_id AND r.group_id=p.group_id
 JOIN destinations d ON d.id=r.destination_id
 WHERE r.released_at IS NULL AND r.cleanup_requested_at IS NULL AND tw_identity.retention_due_v1(r.id)
), jobs AS (
 SELECT j.observed_at,j.last_claimed_at,
  (j.evidence IS NULL OR r.release_reason IS DISTINCT FROM 'verified_absent'
   OR r.released_at IS DISTINCT FROM j.observed_at OR r.cleanup_key IS DISTINCT FROM j.id
   OR NOT EXISTS (SELECT FROM tw_identity.storage_attempts_v2 a
    WHERE a.applicant_reservation_id=r.id AND a.object_id=r.object_id AND a.destination_id=r.destination_id
     AND a.cleaned_at=j.observed_at AND a.recovery_frozen_at=j.observed_at)) AS inconsistent
 FROM tw_identity.document_edits_v1 j LEFT JOIN tw_identity.attachment_reservations r ON r.id=j.old_id
 WHERE j.retention
)
SELECT count(*) AS destinations,count(*) FILTER (WHERE pooled) AS pooled,
 coalesce(sum(applicants),0) AS applicant_holds,coalesce(sum(outputs),0) AS output_holds,
 coalesce(sum(charged),0) AS charged_bytes,coalesce(sum(quota_bytes),0) AS assigned_bytes,
 count(*) FILTER (WHERE charged<>reported) AS charge_mismatches,
 count(*) FILTER (WHERE charged>quota_bytes) AS overdrawn,
 count(*) FILTER (WHERE pooled AND (quota_bytes<>greatest(1,charged) OR max_held_bytes IS DISTINCT FROM
   least(quota_bytes,(SELECT max_held_bytes FROM tw_identity.storage_attempt_budget_v2 WHERE singleton)))) AS pool_mismatches,
 (SELECT coalesce(sum(owner_bytes),0) FROM accounts) AS owner_bytes,
 (SELECT sum(allowance) FROM accounts) AS allowance_bytes,
 (SELECT sum(remaining) FROM accounts) AS unassigned_bytes,
 (SELECT count(*) FROM accounts WHERE allowance IS NULL OR remaining IS NULL) AS unknown_capacity,
 (SELECT count(*) FROM accounts WHERE allocated>allowance OR allowance-allocated<>remaining) AS capacity_alerts,
 (SELECT count(*) FROM tw_identity.rejected_retention_v1) AS policies,
 (SELECT count(*) FROM due WHERE ready) AS due_ready,
 (SELECT count(*) FROM due WHERE NOT ready) AS due_held,
 (SELECT count(*) FROM jobs WHERE observed_at IS NULL) AS pending,
 (SELECT count(*) FROM jobs WHERE observed_at IS NULL AND
   (last_claimed_at IS NULL OR last_claimed_at<now()-interval '15 minutes')) AS retry_review,
 (SELECT count(*) FROM jobs WHERE observed_at IS NOT NULL AND inconsistent) AS release_mismatches
FROM destinations;
