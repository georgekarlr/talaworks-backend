import assert from 'node:assert/strict';
import test from 'node:test';
import {withNavigationPreflight} from './navigation-preflight.mjs';
import {directoryRequest} from './service-directory.mjs';

const origin = 'https://talaworks.ceintelly.com';
const root = 'https://talaworks-api.ceintelly.com/api/v1/';
const env = {FRONTEND_ORIGIN: origin};
const queue = 'organizations/' + crypto.randomUUID() + '/data-received';
const receipt = queue + '/' + crypto.randomUUID() + '/' + crypto.randomUUID();
const maxAge = 'access-control-max-age';
function options(path, method = 'GET', overrides = {}) {
  return new Request(root + path, {method: 'OPTIONS', headers: {
    origin, 'access-control-request-method': method,
    'access-control-request-headers': 'Authorization, X-TalaWorks-Contract', ...overrides
  }});
}
function reply(method, overrides = {}) {
  return new Response(null, {status: 204, headers: {
    'access-control-allow-origin': origin,
    'access-control-allow-methods': method,
    'access-control-allow-headers': 'authorization,content-type,x-talaworks-contract',
    'cache-control': 'no-store', vary: 'Origin, Access-Control-Request-Method, Access-Control-Request-Headers',
    ...overrides
  }});
}

test('only the accepted navigation preflight gets a two-minute lifetime', async () => {
  for (const [method, paths] of [['GET', ['organizations','capabilities',queue,receipt]],
    ['POST', ['action-center','case-activity','service-directory']]]) {
    for (const path of paths) {
      const result = reply(method);
      const expected = new Headers(result.headers);
      expected.set(maxAge, '120');
      const out = await withNavigationPreflight(async () => result)(options(path, method), env);
      assert.equal(out.status, 204);
      assert.deepEqual([...out.headers], [...expected]);
      assert.equal(result.headers.has(maxAge), false);
    }
  }
});

test('auth, attachment, administration, command, other origins and queries pass through unchanged', async () => {
  const result = reply('GET, POST');
  const handle = withNavigationPreflight(() => result);
  for (const request of [
    options('auth/device/refresh','POST'), options('case-activity','GET'), options('organizations','POST'),
    options(receipt + '/commands','POST'), options(queue + '?page=2'), options('subscription-admin','POST'),
    options('files/' + crypto.randomUUID()), options('capabilities','DELETE'),
    options('capabilities','GET',{origin:'https://example.invalid'}),
    options('capabilities','GET',{'access-control-request-headers':'authorization,x-extra'}),
    new Request('https://example.invalid/api/v1/capabilities', options('capabilities'))
  ]) assert.equal(await handle(request, env), result);
  assert.equal(await handle(options(receipt), {FRONTEND_ORIGIN: 'https://example.invalid'}), result);
});

test('a GET cannot extend preflight reuse to a write to the same URL', async () => {
  const original = reply('GET, POST');
  const handle = withNavigationPreflight(() => original);
  const out = await handle(options('organizations'), env);
  assert.equal(out.headers.get('access-control-allow-methods'), 'GET');
  assert.equal(await handle(options('organizations','POST'), env), original);
});

test('failures, unapproved responses and explicit lifetimes are preserved', async () => {
  const req = options(receipt);
  for (const result of [new Response(), ...[401,403,429,503].map(status => new Response(null,{status})),
    reply('POST'), reply('GET',{'access-control-allow-origin':'*'}), reply('GET',{[maxAge]:'0'})]) {
    assert.equal(await withNavigationPreflight(() => result)(req,env),result);
  }
});

test('dispatch is per request including access loss after a successful preflight', async () => {
  const ctx = {};
  let calls = 0;
  const handle = withNavigationPreflight((request, config, context) => {
    calls++;
    assert.equal(config, env);
    assert.equal(context, ctx);
    if (request.method === 'OPTIONS') return reply('GET');
    return new Response(null, {status: calls === 2 ? 200 : 403, headers: {'cache-control':'no-store'}});
  });
  const pre = await handle(options(receipt),env,ctx);
  assert.equal(pre.headers.get(maxAge), '120');
  for (const status of [200,403]) {
    const out = await handle(new Request(root + receipt),env,ctx);
    assert.equal(out.status,status);
    assert.equal(out.headers.get('cache-control'),'no-store');
    assert.equal(out.headers.has(maxAge),false);
  }
  assert.equal(calls,3);
});

test('directory still checks the client and denies a missing contract on POST', async () => {
  const handle = withNavigationPreflight(directoryRequest);
  const path = 'service-directory';
  const success = await handle(options(path,'POST'),env);
  assert.equal(success.headers.get(maxAge),'120');
  const failure = await handle(options(path,'POST',{origin:'https://example.invalid'}),env);
  assert.equal(failure.status,403);
  assert.equal(failure.headers.has(maxAge),false);
  const actual = await handle(new Request(root + path, {method:'POST',headers:{origin}}),env);
  assert.equal(actual.status,400);
  assert.equal(actual.headers.has(maxAge),false);
});
