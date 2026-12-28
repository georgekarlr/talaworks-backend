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

export function createMonitor({emit, now = Date.now, elapsed = () => performance.now()}) {
  let started = minuteOf(now());
  let counters = zero();

  function roll() {
    const current = minuteOf(now());
    if (current <= started) return;
    const row = {
      service: 'talaworks-api', event: 'minute', startMs: started,
      ...counters, alerts: classify(counters),
    };
    // A delayed timer is not evidence of healthy intervening minutes.
    if (current - started > windowMs) row.alerts.push('telemetry_gap');
    counters = zero();
    started = current;
    emit(row);
  }

  function observe(response) {
    const begin = elapsed();
    let complete = false;
    function finish(outcome) {
      if (complete) return;
      complete = true;
      response.off('finish', sent);
      response.off('close', closed);
      roll();
      if (outcome === 'disconnected') {
        counters.disconnected++;
        return;
      }
      counters.requests++;
      if (response.statusCode >= 500 && response.statusCode < 600) counters.serverErrors++;
      if (elapsed() - begin >= slowMs) counters.slowRequests++;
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
