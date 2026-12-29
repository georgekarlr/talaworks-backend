-- Supabase ClickHouse logs, read only. Select a bounded UTC window in the client.
-- Keep other RPCs anonymous. Return only minutes with delayed or failed responses.
SELECT
  minuteUTC,
  count() AS requests,
  count(ms) AS timed,
  countIf(status >= 500 AND status < 600) AS serverErrors,
  countIf(ms >= 1000) AS atLeast1s,
  countIf(ms >= 3000) AS atLeast3s,
  countIf(panel = 'actionCenter' AND ms >= 1000) AS actionCenterDelayed,
  countIf(panel = 'groupDashboard' AND ms >= 1000) AS groupDashboardDelayed,
  countIf(panel = 'other' AND ms >= 1000) AS otherDelayed,
  uniqExactIf(path, panel = 'other' AND ms >= 1000) AS otherDelayedRoutes,
  max(ms) AS maxMs
FROM (
  SELECT
    toStartOfMinute(timestamp) AS minuteUTC,
    log_attributes['request.path'] AS path,
    multiIf(path = '/rest/v1/rpc/tw_action_center_v1', 'actionCenter',
            path = '/rest/v1/rpc/tw_group_dashboard_v1', 'groupDashboard', 'other') AS panel,
    toUInt16OrNull(log_attributes['response.status_code']) AS status,
    toUInt64OrNull(log_attributes['response.headers.x_envoy_upstream_service_time']) AS ms
  FROM logs
  WHERE source = 'edge_logs'
    AND log_attributes['request.method'] = 'POST'
    AND startsWith(log_attributes['request.path'], '/rest/v1/rpc/')
)
GROUP BY minuteUTC
HAVING atLeast1s > 0 OR serverErrors > 0
ORDER BY minuteUTC
