import assert from 'node:assert/strict';
import test from 'node:test';
import {withNavigationPreflight} from './navigation-preflight.mjs';
import {serveDevice} from '../../src/workers/device-session.mjs';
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

test('unapproved auth, attachment, administration, command, other origins and queries pass through unchanged', async () => {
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

const device='auth/device/refresh';
const fields='content-type,x-talaworks-contract,x-talaworks-device';
function handshake(changes={}){
  return options(device,'POST',{'access-control-request-headers':fields,...changes});
}
const acceptDevice=(changes={})=>reply('POST',{
  'access-control-allow-credentials':'true','access-control-allow-headers':fields,...changes
});

test('only successful refresh OPTIONS can reuse the approved method and exact headers',async()=>{
  const result=acceptDevice();
  const handle=withNavigationPreflight(()=>result);
  const pre=await handle(handshake({'access-control-request-headers':'X-TalaWorks-Device, Content-Type, X-TalaWorks-Contract'}),env);
  const expected=new Headers(result.headers);expected.set(maxAge,'600');
  assert.equal(pre.status,204);
  assert.deepEqual([...pre.headers],[...expected]);
  assert.equal(result.headers.has(maxAge),false);
  for(const path of ['auth/device/sign-in','auth/device/sign-out','auth/refresh',device+'/',device+'?q=1',device+'?']){
    assert.equal(await handle(options(path,'POST',{'access-control-request-headers':fields}),env),result);
  }
  for(const h of ['content-type',fields+',authorization',fields+',x-other','',fields+',content-type']){
    assert.equal(await handle(handshake({'access-control-request-headers':h}),env),result);
  }
  for(const changes of [{origin:'https://other.invalid'},{cookie:'fixture'},{authorization:'fixture'},
     {'access-control-request-method':'GET'}]){
    assert.equal(await handle(handshake(changes),env),result);
  }
});

test('only the exact refresh preflight can outlast the two-minute navigation window',async()=>{
  const dispatch=withNavigationPreflight(request=>request.method==='POST'
    ? new Response(null,{status:401,headers:{'cache-control':'no-store'}})
    : acceptDevice());
  for(const path of [device,'case-activity','service-directory','action-center']){
    const response=await dispatch(options(path,'POST',{'access-control-request-headers':fields}),env);
    assert.equal(response.headers.get(maxAge),path===device?'600':'120');
  }
  for(const path of [device+'?other=1',device+'/',device+'?', 'auth/device/sign-in','auth/device/sign-out','auth/reset-password']){
    const response=await dispatch(options(path,'POST',{'access-control-request-headers':fields}),env);
    assert.equal(response.headers.has(maxAge),false);
  }
  for(const change of [{cookie:'test'},{authorization:'Bearer fixture'},{origin:'https://other.invalid'}])
    assert.equal((await dispatch(handshake(change),env)).headers.has(maxAge),false);
  const denied=await dispatch(new Request(root+device,{method:'POST',headers:{origin}}),env);
  assert.equal(denied.status,401);
  assert.equal(denied.headers.has(maxAge),false);
  assert.equal(denied.headers.get('cache-control'),'no-store');
});

test('an incomplete or broadened refresh preflight receives no lifetime override',async()=>{
  for(const change of [{'access-control-allow-credentials':'false'},{'cache-control':'public'},
    {'access-control-allow-methods':'POST, PUT'},{'access-control-allow-headers':fields+',authorization'},
    {'access-control-allow-headers':'*'},{'set-cookie':'fixture'},{'access-control-allow-origin':'*'},
    {'access-control-max-age':'0'}]){
    const response=acceptDevice(change);
    assert.equal(await withNavigationPreflight(()=>response)(handshake(),env),response);
  }
});

test('the deployed device handler still enforces origin, rate limit and cookie on every POST',async()=>{
  const config={...env,TALAWORKS_WORKER_SESSION_REVIEWED:'true',TALAWORKS_DEVICE_KEY:'a'.repeat(64)};
  let limits=0,provider=0;
  const identity={credentials:{},gateway:{rotateBoundSession:async()=>{provider++;throw Error('not reached');}}};
  const handle=withNavigationPreflight((req,e)=>serveDevice(req,e,origin,identity,'refresh',
    async()=>++limits===1?'allowed':'limited',async request=>({request})));
  const pre=await handle(handshake(),config);
  assert.equal(pre.status,204);assert.equal(pre.headers.get(maxAge),'600');
  assert.equal(pre.headers.has('set-cookie'),false);assert.equal(limits,0);
  const denied=await handle(handshake({origin:'https://other.invalid'}),config);
  assert.equal(denied.status,403);assert.equal(denied.headers.has(maxAge),false);
  const off=await handle(handshake(),env);
  assert.equal(off.status,503);assert.equal(off.headers.has(maxAge),false);
  for(const status of [401,429,403]){
    const actual=await handle(new Request(root+device,{method:'POST',body:'{}',headers:{
      origin:status===403?'https://other.invalid':origin,'content-type':'application/json',
      'x-talaworks-contract':'2026-11-30.v1','x-talaworks-device':crypto.randomUUID()
    }}),config);
    assert.equal(actual.status,status);
    assert.equal(actual.headers.get('cache-control'),'no-store');
    assert.equal(actual.headers.has(maxAge),false);
  }
  assert.equal(provider,0);assert.equal(limits,2);
});
