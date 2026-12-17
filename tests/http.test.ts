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

test('pricing preview accepts only credential-free GET and performs no provider calls', async () => {
  let calls = 0;
  const app = createApp({url:'https://example.invalid',publishableKey:'sb_publishable_test'},
    async () => { calls++; throw new Error('Unexpected provider call'); });
  app.listen(0, '127.0.0.1');
  await once(app, 'listening');
  const url = 'http://127.0.0.1:' + (app.address() as AddressInfo).port + '/api/v1/pricing/standard';
  try {
    const response = await fetch(url);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('cache-control'), 'no-store');
    const catalog = await response.json();
    assert.equal(catalog.pricingVersion, '2026.12-standard-v1');
    assert.equal(catalog.entitlementGranted, false);
    assert.equal(catalog.checkoutAvailable, false);
    assert.equal((await fetch(url+'?account=1')).status, 400);
    assert.equal((await fetch(url,{headers:{authorization:'Bearer fixture'}})).status, 400);
    assert.equal((await fetch(url,{headers:{cookie:'fixture=1'}})).status, 400);
    assert.equal((await fetch(url,{method:'POST'})).status, 405);
    assert.equal(calls, 0);
  } finally {
    await new Promise<void>((resolve,reject)=>app.close(err=>err?reject(err):resolve()));
  }
});
