import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {createServer} from 'node:http';
import {channel} from 'node:diagnostics_channel';
import {createMonitor, classify, windowMs} from '../src/ops/service-monitor.mjs';

function fixture() {
  let time = 0;
  const rows = [];
  const monitor = createMonitor({now: () => time, elapsed: () => time, emit: row => rows.push(row)});
  function request(statusCode, ms = 1, event = 'finish') {
    const response = Object.assign(new EventEmitter(), {statusCode});
    monitor.observe(response);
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
  const observe = ({response}) => f.monitor.observe(response);
  const server = createServer((req, res) => { res.writeHead(503); res.end(); });
  http.subscribe(observe);
  try {
    await new Promise((resolve, reject) => server.once('error', reject).listen(0, '127.0.0.1', resolve));
    const result = await fetch('http://127.0.0.1:' + server.address().port + '/private-example');
    await result.text();
    const row = f.roll();
    assert.equal(row.requests, 1);
    assert.deepEqual(row.alerts, ['http_5xx']);
    assert.ok(!JSON.stringify(row).includes('private-example'));
  } finally {
    http.unsubscribe(observe);
    server.close();
  }
});
