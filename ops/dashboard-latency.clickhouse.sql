-- Supabase Logs (ClickHouse), read only. Set a bounded UTC window in the log client.
-- These are upstream response timings, separate from Node HTTP completion timings.
SELECT
  panel,
  count() AS requests,
  countIf(status >= 400 AND status < 500) AS clientErrors,
  countIf(status >= 500 AND status < 600) AS serverErrors,
  countIf(status IS NULL OR status < 100 OR status >= 600) AS unknownStatus,
  count(ms) AS timed,
  countIf(ms < 100) AS under100Ms,
  countIf(ms < 250) AS under250Ms,
  countIf(ms < 500) AS under500Ms,
  countIf(ms < 1000) AS under1000Ms,
  countIf(ms >= 3000) AS slowRequests,
  max(ms) AS maxMs,
  quantileExact(0.50)(ms) AS medianMs,
  quantileExact(0.95)(ms) AS p95Ms,
  quantileExact(0.99)(ms) AS p99Ms
FROM (
  SELECT
    if(log_attributes['request.path'] = '/rest/v1/rpc/tw_action_center_v1',
       'actionCenter', 'groupDashboard') AS panel,
    toUInt16OrNull(log_attributes['response.status_code']) AS status,
    toUInt64OrNull(log_attributes['response.headers.x_envoy_upstream_service_time']) AS ms
  FROM logs
  WHERE source = 'edge_logs'
    AND log_attributes['request.method'] = 'POST'
    AND log_attributes['request.path'] IN (
      '/rest/v1/rpc/tw_action_center_v1', '/rest/v1/rpc/tw_group_dashboard_v1'
    )
)
GROUP BY panel
ORDER BY panel
