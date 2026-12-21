import test from 'node:test';
import assert from 'node:assert/strict';
import {composeBillingCanonicalCandidate} from '../src/workers/billing-canonical-composition.ts';
import {billingCanonicalFixture} from './fixtures/billing-canonical-env.ts';

const host='https://talaworks-api.ceintelly.com';
const front='https://talaworks.ceintelly.com';
const uuid='01234567-89ab-cdef-0123-456789abcdef';
const userPath='/api/v1/billing/invoices/'+uuid+'/status';
const providerPath='/api/v1/webhooks/paymongo';
const request=(path:string,origin=host)=>new Request(origin+path,{headers:{origin:front}});
const noNetwork:typeof fetch=async()=>{throw Error('Unexpected network call');};
function fixture(){
 const {env}=billingCanonicalFixture(),events:string[]=[];
 const requestBindings={},ctx={};
 const http={
  identityHttp:noNetwork.bind(null),userRpcHttp:noNetwork.bind(null),
  providerRpcHttp:noNetwork.bind(null),providerHttp:noNetwork.bind(null)
 };
 const existing=async(r:Request,b:unknown,c:unknown)=>{
  assert.equal(b,requestBindings);assert.equal(c,ctx);
  events.push('base:'+new URL(r.url).pathname);
  return Response.json({base:true});
 };
 const factories:Parameters<typeof composeBillingCanonicalCandidate>[2]={
  user(config){
   assert.equal(config.identityHttp,http.identityHttp);
   assert.equal(config.rpcHttp,http.userRpcHttp);
   assert.equal(config.providerHttp,http.providerHttp);
   assert.ok(!('webhookSecret' in config.billing));
   events.push('init:user');
   return {dispatch:async()=>{events.push('user');return Response.json({user:true});}};
  },
  provider(config){
   assert.equal(config.rpcHttp,http.providerRpcHttp);
   assert.ok(!('providerHttp' in config)&&!('identityHttp' in config));
   assert.ok(!('providerKey' in config.ingress));
   events.push('init:provider');
   return {dispatch:async()=>{events.push('provider');return Response.json({provider:true});}};
  }
 };
 return {env,events,http,factories,existing,requestBindings,ctx};
}
function make(f:ReturnType<typeof fixture>){
 const app=composeBillingCanonicalCandidate(f.env,f.http,f.factories,f.existing);
 return (r:Request)=>app.fetch(r,f.requestBindings,f.ctx);
}

test('unrelated storage, capabilities, identity and legacy paths preserve base request context without billing initialization',async()=>{
 const f=fixture();
 Object.defineProperty(f.env,'TALAWORKS_BILLING_USER_PROVIDER_KEY',{get(){throw Error('unexpected secret read');}});
 const dispatch=make(f);
 const paths=['/health','/ready','/api/v1/_operator/worker-check','/api/v1/auth/session','/api/v1/capabilities','/api/v1/data-submissions/'+uuid+'/attachments','/api/v1/data-submissions/invalid/attachments','/api/v1/billing?orgId='+uuid,'/api/v1/billing/custom-quote'];
 for(const path of paths)assert.deepEqual(await (await dispatch(request(path))).json(),{base:true});
 assert.deepEqual(f.events,paths.map(p=>'base:'+new URL(host+p).pathname));
});
test('off at construction stays off; reserved paths do not read credentials or fall back',async()=>{
 const f=fixture();f.env.TALAWORKS_BILLING_INTEGRATION_REVIEWED='false';
 Object.defineProperty(f.env,'TALAWORKS_BILLING_USER_PROVIDER_KEY',{get(){throw Error('unexpected secret read');}});
 const dispatch=make(f);f.env.TALAWORKS_BILLING_INTEGRATION_REVIEWED='true';
 for(const p of [userPath,providerPath,'/api/v1/billing/unknown']){
  const response=await dispatch(request(p));assert.equal(response.status,503);
  assert.equal(response.headers.get('access-control-allow-origin'),p===providerPath?null:front);
 }
 assert.deepEqual(f.events,[]);
});
test('foreign hosts and malformed reserved paths cannot initialize either lane',async()=>{
 const f=fixture(),dispatch=make(f);
 for(const r of [request(userPath,'https://foreign.invalid'),request('/api/v1/billing/invoices/INVALID/status'),request(providerPath+'/extra'),request('/api/v1/billing/custom-quote/extra')])assert.equal((await dispatch(r)).status,503);
 assert.deepEqual(f.events,[]);
});
test('first exact request initializes both factories once and routes distinct transport projections',async()=>{
 const f=fixture(),dispatch=make(f);
 const responses=await Promise.all([dispatch(request(userPath)),dispatch(request(providerPath)),dispatch(request(userPath))]);
 assert.deepEqual(await Promise.all(responses.map(r=>r.json())),[{user:true},{provider:true},{user:true}]);
 assert.deepEqual(f.events,['init:user','init:provider','user','provider','user']);
 assert.deepEqual(await (await dispatch(request('/api/v1/capabilities'))).json(),{base:true});
});
test('invalid binding or either factory failure closes both lanes without retry or fallback',async()=>{
 for(const mode of ['config','user','provider','dispatch'] as const){
  const f=fixture();
  if(mode==='config')f.env.TALAWORKS_BILLING_PROVIDER_MERCHANT_REFERENCE='wrong';
  if(mode==='user')f.factories={...f.factories,user:()=>{f.events.push('failed:user');throw Error('secret error');}};
  if(mode==='provider')f.factories={...f.factories,provider:()=>{f.events.push('failed:provider');throw Error('secret error');}};
  if(mode==='dispatch')f.factories={...f.factories,provider:()=>({dispatch:null as never})};
  const dispatch=make(f);
  for(const p of [userPath,providerPath,userPath]){
   const result=await dispatch(request(p));assert.equal(result.status,503);
   assert.deepEqual(await result.json(),{error:'SERVICE_UNAVAILABLE'});
  }
  const expected=mode==='config'?[]:mode==='user'?['failed:user']:mode==='provider'?['init:user','failed:provider']:['init:user'];
  assert.deepEqual(f.events,expected);
  assert.deepEqual(await (await dispatch(request('/health'))).json(),{base:true});
 }
});
test('selected lane exceptions never reach the existing dispatcher or other lane',async()=>{
 const f=fixture(),user=f.factories.user;
 f.factories={...f.factories,user(c){user(c);return {dispatch:async()=>{f.events.push('user-failed');throw Error('private');}};}};
 const dispatch=make(f);
 const u=await dispatch(request(userPath)),p=await dispatch(request(providerPath));
 assert.equal(u.status,503);assert.deepEqual(await u.json(),{error:'SERVICE_UNAVAILABLE'});
 assert.deepEqual(await p.json(),{provider:true});
 assert.deepEqual(f.events,['init:user','init:provider','user-failed','provider']);
});
