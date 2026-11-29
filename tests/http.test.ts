import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import type { AddressInfo } from 'node:net';
import { createApp } from '../src/http/app.ts';

test('health, readiness, method handling and unknown routes', async () => {
  const app = createApp();
  app.listen(0, '127.0.0.1');
  await once(app, 'listening');
  const origin = 'http://127.0.0.1:' + (app.address() as AddressInfo).port;
  try {
    const health = await fetch(origin + '/api/v1/health');
    assert.equal(health.status, 200);
    assert.equal((await health.json()).status, 'ok');
    assert.equal((await fetch(origin + '/ready')).status, 503);
    assert.equal((await fetch(origin + '/health', { method: 'POST' })).status, 405);
    assert.equal((await fetch(origin + '/api/v1/organizations')).status, 503);
  } finally {
    await new Promise<void>((resolve, reject) => app.close(err => err ? reject(err) : resolve()));
  }
});
