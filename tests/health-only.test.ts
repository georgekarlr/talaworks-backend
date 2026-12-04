import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {readFileSync} from 'node:fs';
import type {AddressInfo} from 'node:net';
import {createHealthOnlyServer,verifyHealthOnly} from '../src/ops/health-only.ts';
test('health-only backend exposes liveness but denies readiness, auth, capability and multipart routes',async()=>{
 const server=createHealthOnlyServer();
 server.listen(0,'127.0.0.1');await once(server,'listening');
 try{
  const port=(server.address() as AddressInfo).port;
  await verifyHealthOnly(port);
  const r=await fetch('http://127.0.0.1:'+port+'/api/v1/auth/sign-in',{method:'POST'});
  assert.equal(r.status,503);
 }finally{server.closeAllConnections();await new Promise<void>(resolve=>server.close(()=>resolve()));}
});
test('health-only verification rejects an operational or unexpected response',async()=>{
 await assert.rejects(verifyHealthOnly(8080,async()=>Response.json({status:'ready'},{headers:{'cache-control':'no-store'}})),/HEALTH_ONLY_UNCONFIRMED/);
 await assert.rejects(verifyHealthOnly(0),/HEALTH_ONLY_UNCONFIRMED/);
});
test('manual service has no credential mounts or activation environment and fixes loopback-only check',()=>{
 const s=readFileSync(new URL('../ops/systemd/talaworks-health-only.service',import.meta.url),'utf8');
 assert.ok(s.includes('User=talaworks-api\n'));assert.ok(s.includes('IPAddressDeny=any\nIPAddressAllow=127.0.0.1/32\n'));
 assert.ok(s.includes('Restart=no\n'));assert.ok(!s.includes('[Install]'));
 assert.ok(!/^\s*(EnvironmentFile|Environment|LoadCredential|SetCredential)=/m.test(s));
 assert.equal(s.split('\n').filter(x=>x.startsWith('Exec')).length,2);
 assert.ok(s.split('\n').filter(x=>x.startsWith('Exec')).every(x=>x.includes('/usr/bin/env -i PATH=/usr/bin:/bin')));
});
