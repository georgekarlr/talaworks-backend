// Provider-independent, one-minute counts. Never retain the request or the error.
export const slowMs = 3000;
export const windowMs = 60_000;
export const minuteOf = time => Math.floor(time / windowMs) * windowMs;

export function classify({serverErrors, slowRequests, failures}) {
  return [
    ...(serverErrors >= 1 ? ['http_5xx'] : []),
    ...(slowRequests >= 3 ? ['slow_api'] : []),
    ...(failures >= 1 ? ['runtime_failure'] : []),
  ];
}

const zero = () => ({requests: 0, serverErrors: 0, slowRequests: 0, failures: 0, disconnected: 0});

// Only pass a fixed label to the completion listener. Never keep a URL or request.
export function dashboardRoute({method, url}) {
  if (method !== 'POST') return;
  if (url === '/api/v1/action-center') return 'actionCenter';
  if (url === '/api/v1/group-dashboard') return 'groupDashboard';
}

const emptyRoute = () => ({
  requests: 0, clientErrors: 0, serverErrors: 0, disconnected: 0,
  under100Ms: 0, under250Ms: 0, under500Ms: 0, under1000Ms: 0, slowRequests: 0, maxMs: null,
});
const emptyDashboard = () => ({actionCenter: emptyRoute(), groupDashboard: emptyRoute()});

function recordRoute(row, status, ms) {
  row.requests++;
  if (status >= 400 && status < 500) row.clientErrors++;
  if (status >= 500 && status < 600) row.serverErrors++;
  // Cumulative counts can be summed across minutes and replicas.
  if (ms < 100) row.under100Ms++;
  if (ms < 250) row.under250Ms++;
  if (ms < 500) row.under500Ms++;
  if (ms < 1000) row.under1000Ms++;
  if (ms >= slowMs) row.slowRequests++;
  row.maxMs = Math.max(row.maxMs ?? 0, Math.floor(ms));
}

export function createMonitor({emit, now = Date.now, elapsed = () => performance.now()}) {
  let started = minuteOf(now());
  let counters = zero();
  let dashboard = emptyDashboard();

  function roll() {
    const current = minuteOf(now());
    if (current <= started) return;
    const row = {
      service: 'talaworks-api', event: 'minute', startMs: started,
      ...counters, dashboard, alerts: classify(counters),
    };
    // A delayed timer is not evidence of healthy intervening minutes.
    if (current - started > windowMs) row.alerts.push('telemetry_gap');
    counters = zero();
    dashboard = emptyDashboard();
    started = current;
    emit(row);
  }

  function observe(response, route) {
    const begin = elapsed();
    let complete = false;
    function finish(outcome) {
      if (complete) return;
      complete = true;
      response.off('finish', sent);
      response.off('close', closed);
      roll();
      const panel = route === 'actionCenter' || route === 'groupDashboard' ? dashboard[route] : undefined;
      if (outcome === 'disconnected') {
        counters.disconnected++;
        if (panel) panel.disconnected++;
        return;
      }
      const duration = elapsed() - begin;
      counters.requests++;
      if (response.statusCode >= 500 && response.statusCode < 600) counters.serverErrors++;
      if (duration >= slowMs) counters.slowRequests++;
      if (panel) recordRoute(panel, response.statusCode, duration);
    }
    const sent = () => finish('sent');
    const closed = () => finish(response.writableFinished ? 'sent' : 'disconnected');
    response.once('finish', sent);
    response.once('close', closed);
  }

  // A fatal exception can end the process before the next minute boundary.
  function fatal() {
    emit({service: 'talaworks-api', event: 'fatal', startMs: minuteOf(now()),
      ...zero(), failures: 1, alerts: ['runtime_failure']});
  }
  return {observe, roll, fatal};
}
