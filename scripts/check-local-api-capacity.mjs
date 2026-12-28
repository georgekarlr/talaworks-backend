// Loopback only. No deploy URL, user input, external credentials or database access.
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {setTimeout as pause} from 'node:timers/promises';
import {createApp} from '../src/http/app.ts';
import {createMonitor} from '../src/ops/service-monitor.mjs';

const routes = ['auth/session','capabilities','organizations','organizations'];
const tokenAt = index => 'local_fixture_request_' + index;
let verified = 0, reads = 0, forbidden = 0;
const gateway = {
  async verify(token) {
    assert.match(token, /^local_fixture_request_\d+$/);
    verified++;
    await pause(20);
  },
  async rpc(name, token) {
    assert.ok(['tw_c2_session','tw_c2_orgs'].includes(name));
    reads++;
    await pause(45);
    return name === 'tw_c2_orgs' ? [{fixture:token}] : {fixture:token};
  },
};
const server = createApp(undefined, async () => {
  forbidden++;
  throw Error('External access disabled');
}, undefined, undefined, {gateway, credentials:null});
const logs = [];
let minute = 0;
const monitor = createMonitor({emit: row => logs.push(row), now: () => minute});
server.on('request', (_,response) => monitor.observe(response));
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = 'http://127.0.0.1:' + server.address().port;
let serial = 0;
async function wave(concurrency, count) {
  const durations = [];
  const start = performance.now();
  const base = serial;
  async function user() {
    while (serial - base < count) {
      const id = serial++;
      const path = routes[id % routes.length];
      const token = tokenAt(id);
      const t = performance.now();
      const response = await fetch(origin + '/api/v1/' + path, {
        redirect: 'error', signal: AbortSignal.timeout(5000),
        headers: {authorization:'Bearer ' + token},
      });
      assert.equal(response.status,200);
      const body = await response.json();
      if (path === 'capabilities') assert.ok(body.capabilities);
      else assert.equal((Array.isArray(body) ? body[0] : body).fixture, token);
      durations.push(performance.now() - t);
    }
  }
  await Promise.all(Array.from({length:concurrency}, user));
  assert.equal(durations.length, count);
  const elapsed = performance.now() - start;
  durations.sort((a,b) => a-b);
  const pct = p => Math.round(durations[Math.ceil(p * count) - 1]);
  minute += 60000;
  monitor.roll();
  const row = logs.at(-1);
  assert.equal(row.requests,count);
  assert.deepEqual(row.alerts,[]);
  assert.equal(row.disconnected,0);
  console.log(JSON.stringify({concurrency,count,elapsedMs:Math.round(elapsed),
    requestsPerSecond:Math.round(count * 1000 / elapsed),p50:pct(.5),p95:pct(.95),p99:pct(.99)}));
}
try {
  const waves=process.argv.includes('--steady')?[[8,9000]]:[[1,16],[8,128],[32,512],[64,1024]];
  for (const [workers,count] of waves) await wave(workers,count);
  assert.equal(verified,serial);
  assert.equal(reads,serial*3/4);
  assert.equal(forbidden,0);
  console.log(JSON.stringify({verified,reads,forbidden}));
} finally {
  server.close();
  server.closeAllConnections();
}
