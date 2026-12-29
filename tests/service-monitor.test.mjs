import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {createServer} from 'node:http';
import {channel} from 'node:diagnostics_channel';
import {createMonitor, classify, dashboardRoute, windowMs} from '../src/ops/service-monitor.mjs';

function fixture() {
  let time = 0;
  const rows = [];
  const monitor = createMonitor({now: () => time, elapsed: () => time, emit: row => rows.push(row)});
  function request(statusCode, ms = 1, event = 'finish', route) {
    const response = Object.assign(new EventEmitter(), {statusCode});
    monitor.observe(response, route);
    time += ms;
    response.emit(event);
    response.emit('close');
  }
  function roll(delta = windowMs) {
    time += delta;
    monitor.roll();
    return rows.at(-1);
  }
  return {monitor, rows, request, roll};
}

test('thresholds include boundaries and reset after one minute', () => {
  const f = fixture();
  f.request(500, 3000);
  f.request(200, 3001);
  f.request(200, 3000);
  const row = f.roll();
  assert.deepEqual(row.alerts, ['http_5xx','slow_api']);
  assert.equal(row.requests, 3);
  assert.equal(row.serverErrors, 1);
  assert.deepEqual(f.roll().alerts, []);
});

test('client closes and ordinary 4xx responses stay out of server alerts', () => {
  const f = fixture();
  f.request(503, 4000, 'close');
  f.request(403, 2999);
  f.request(200, 3000);
  f.request(200, 3000);
  const row = f.roll();
  assert.equal(row.disconnected, 1);
  assert.equal(row.requests, 3);
  assert.equal(row.slowRequests, 2);
  assert.deepEqual(row.alerts, []);
});

test('fatal signal is immediate and excludes exception content', () => {
  const f = fixture();
  f.monitor.fatal(new Error('private string'));
  assert.deepEqual(f.rows[0].alerts, ['runtime_failure']);
  assert.deepEqual(classify(f.rows[0]), f.rows[0].alerts);
  assert.ok(!JSON.stringify(f.rows).includes('private string'));
});

test('report a timer gap and assign an in-flight request to its completion minute', () => {
  const f = fixture();
  f.request(200, windowMs * 2);
  assert.deepEqual(f.rows[0].alerts, ['telemetry_gap']);
  assert.equal(f.rows[0].requests, 0);
  assert.equal(f.roll().requests, 1);
});

test('Node HTTP channel counts a real loopback response once without request metadata', async () => {
  const f = fixture();
  const http = channel('http.server.request.start');
  const observe = ({request, response}) => f.monitor.observe(response, dashboardRoute(request));
  const server = createServer((req, res) => { res.writeHead(503); res.end(); });
  http.subscribe(observe);
  try {
    await new Promise((resolve, reject) => server.once('error', reject).listen(0, '127.0.0.1', resolve));
    const origin = 'http://127.0.0.1:' + server.address().port;
    await Promise.all([
      ['/api/v1/action-center', 'POST'],
      ['/api/v1/group-dashboard', 'POST'],
      ['/api/v1/action-center', 'GET'],
      ['/api/v1/action-center?private-example', 'POST'],
      ['/api/v1/group-dashboard/extra', 'POST'],
      ['/private-example', 'POST'],
    ].map(async ([path, method]) => {
      const result = await fetch(origin + path, {
        method, headers: {authorization: 'Bearer private-example'},
        body: method === 'POST' ? 'private-example' : undefined,
      });
      await result.text();
    }));
    const row = f.roll();
    assert.equal(row.requests, 6);
    assert.equal(row.serverErrors, 6);
    assert.deepEqual(Object.keys(row.dashboard), ['actionCenter', 'groupDashboard']);
    for (const panel of Object.values(row.dashboard)) {
      assert.equal(panel.requests, 1);
      assert.equal(panel.serverErrors, 1);
    }
    assert.deepEqual(row.alerts, ['http_5xx']);
    assert.ok(!JSON.stringify(row).includes('private-example'));
  } finally {
    http.unsubscribe(observe);
    server.close();
  }
});

test('cumulative route counters use strict time bounds and separate HTTP outcomes', () => {
  const f = fixture();
  for (const ms of [99.5, 100, 250, 500, 1000, 2999, 3000]) f.request(200, ms, 'finish', 'actionCenter');
  f.request(403, 31, 'finish', 'groupDashboard');
  f.request(500, 3100, 'finish', 'groupDashboard');
  f.request(502, 4200, 'close', 'actionCenter');
  f.request(200, 3500, 'finish', 'unrecognized');
  const row = f.roll();
  assert.deepEqual(row.dashboard.actionCenter, {
    requests: 7, clientErrors: 0, serverErrors: 0, disconnected: 1,
    under100Ms: 1, under250Ms: 2, under500Ms: 3, under1000Ms: 4, slowRequests: 1, maxMs: 3000,
  });
  assert.deepEqual(row.dashboard.groupDashboard, {
    requests: 2, clientErrors: 1, serverErrors: 1, disconnected: 0,
    under100Ms: 1, under250Ms: 1, under500Ms: 1, under1000Ms: 1, slowRequests: 1, maxMs: 3100,
  });
  assert.equal(row.requests, 10);
  assert.equal(row.slowRequests, 3);
  assert.deepEqual(row.alerts, ['http_5xx', 'slow_api']);
  assert.ok(!JSON.stringify(row).includes('unrecognized'));
  for (const panel of Object.values(f.roll().dashboard)) {
    assert.equal(panel.requests, 0);
    assert.equal(panel.maxMs, null);
  }
});

test('an outstanding response belongs to its completion minute even after another roll', () => {
  const f = fixture();
  const response = Object.assign(new EventEmitter(), {statusCode: 200, writableFinished: true});
  f.monitor.observe(response, 'actionCenter');
  const earlier = f.roll();
  response.emit('close');
  response.emit('finish');
  const current = f.roll();
  assert.equal(earlier.dashboard.actionCenter.requests, 0);
  assert.equal(current.dashboard.actionCenter.requests, 1);
  assert.equal(current.dashboard.actionCenter.maxMs, windowMs);
  assert.equal(current.dashboard.actionCenter.slowRequests, 1);
  assert.equal(current.dashboard.actionCenter.disconnected, 0);
});
