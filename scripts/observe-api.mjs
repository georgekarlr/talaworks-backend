// Optional preload for a dedicated TalaWorks Node HTTP server.
import {channel} from 'node:diagnostics_channel';
import {writeSync} from 'node:fs';
import {createMonitor, dashboardRoute, windowMs} from '../src/ops/service-monitor.mjs';

const monitor = createMonitor({
  emit(row) {
    // Do not turn a failed log sink into an application failure.
    try { writeSync(2, JSON.stringify(row) + '\n'); } catch { /* monitor missing heartbeats externally */ }
  },
});
channel('http.server.request.start').subscribe(({request, response}) =>
  monitor.observe(response, dashboardRoute(request)));
// Observing an uncaught exception does not intercept the default exit.
process.on('uncaughtExceptionMonitor', () => monitor.fatal());
function tick() {
  monitor.roll();
  setTimeout(tick, windowMs - Date.now() % windowMs).unref();
}
tick();
