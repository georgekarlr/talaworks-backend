import test from 'node:test';
import assert from 'node:assert/strict';
import {nativeIdentityProbe} from '../src/workers/native-identity-probe.ts';
import type {IdentityRuntime} from '../src/http/identity-runtime.ts';
import {ApiError} from '../src/http/gateway.ts';
test('native identity probe has fixed routes and never returns provider payloads',async()=>{
 const calls:string[]=[];
 const runtime={gateway:{ready:async()=>{calls.push('ready');return true;}},credentials:{issue:async()=>{calls.push('issue');return {secret:'fixture'};}}} as unknown as IdentityRuntime;
 for(const path of ['/health','/ready','/api/v1/auth/options','/api/v1/auth/encryption-key']){
  const r=await nativeIdentityProbe(path,runtime);
  assert.equal(r.status,200);assert.equal(await r.text(),'');assert.equal(r.headers.get('cache-control'),'no-store');
 }
 assert.equal((await nativeIdentityProbe('/api/v1/auth/sign-in',runtime)).status,404);
 assert.deepEqual(calls,['ready','issue']);
});
test('native identity probe fails closed for missing services or provider rejection',async()=>{
 const empty={gateway:null,credentials:null};
 assert.equal((await nativeIdentityProbe('/health',empty)).status,200);
 assert.equal((await nativeIdentityProbe('/ready',empty)).status,503);
 const runtime={gateway:{ready:async()=>false},credentials:{issue:async()=>{throw new ApiError(403,'private fixture');}}} as unknown as IdentityRuntime;
 assert.equal((await nativeIdentityProbe('/ready',runtime)).status,503);
 const r=await nativeIdentityProbe('/api/v1/auth/encryption-key',runtime);
 assert.equal(r.status,403);assert.equal(await r.text(),'');
});

test('readiness diagnostics use fixed categories without provider details',async()=>{
 const empty={gateway:null,credentials:null};
 for(const stage of ['configuration','credentialInitialization','httpAdapter'] as const){
  const r=await nativeIdentityProbe('/ready',empty,stage);
  assert.equal(r.status,503);assert.equal(r.headers.get('x-talaworks-internal-readiness-stage'),stage);assert.equal(await r.text(),'');
 }
 for(const [ready,stage] of [[async()=>false,'providerVersion'],[async()=>{throw Error('private fixture');},'providerRequest']] as const){
  const runtime={gateway:{ready},credentials:{}} as unknown as IdentityRuntime;
  const r=await nativeIdentityProbe('/ready',runtime);
  assert.equal(r.status,503);assert.equal(r.headers.get('x-talaworks-internal-readiness-stage'),stage);assert.equal(await r.text(),'');
 }
});
