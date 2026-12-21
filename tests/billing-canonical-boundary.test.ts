import {test} from 'node:test';
import assert from 'node:assert/strict';
import {BILLING_RELEASE,billingReleaseReviewed,createBillingCanonicalBoundary} from '../src/workers/billing-canonical-boundary.ts';

const host='https://talaworks-api.ceintelly.com';
const front='https://talaworks.ceintelly.com';
const userPath='/api/v1/billing/invoices/01234567-89ab-cdef-0123-456789abcdef/status';
const webhookPath='/api/v1/webhooks/paymongo';
const gates={
 TALAWORKS_BILLING_RELEASE:BILLING_RELEASE,
 TALAWORKS_BILLING_INTEGRATION_REVIEWED:'true',
 TALAWORKS_WORKER_API_REVIEWED:'true',
 TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',
 TALAWORKS_WORKER_ACCEPTANCE_REVIEWED:'false',
 TALAWORKS_WORKER_PROBE_REVIEWED:'false'
};
const request=(path:string,origin=front,method='GET',base=host)=>new Request(base+path,{method,headers:{origin}});
function fixture(env:Record<string,unknown>,both=true){
 const calls:string[]=[];
 const base=async(r:Request)=>{calls.push('base');return new Response('base',{status:200});};
 const user=async(r:Request)=>{calls.push('user');return new Response('user',{status:200});};
 const provider=async(r:Request)=>{calls.push('provider');return new Response('provider',{status:200});};
 const dispatch=createBillingCanonicalBoundary(env,both?{user,provider}:undefined);
 return {calls,fetch:(r:Request)=>dispatch(r,base)};
}
test('default off and missing or incorrect review gates never invoke any lane',async()=>{
 for(const env of [{},...Object.keys(gates).map(key=>({...gates,[key]:undefined})),{...gates,TALAWORKS_BILLING_INTEGRATION_REVIEWED:true},{...gates,TALAWORKS_WORKER_PROBE_REVIEWED:'true'}]){
  assert.equal(billingReleaseReviewed(env),false);
  const f=fixture(env);
  for(const p of [userPath,webhookPath]){
   const response=await f.fetch(request(p));
   assert.equal(response.status,503);
   assert.equal(response.headers.get('cache-control'),'no-store');
   assert.equal(response.headers.get('access-control-allow-origin'),p===userPath?front:null);
  }
  assert.deepEqual(f.calls,[]);
 }
});
test('review gates alone cannot select a missing serving composition',async()=>{
 const f=fixture(gates,false);
 assert.equal(billingReleaseReviewed(gates),true);
 assert.equal((await f.fetch(request(userPath))).status,503);
 assert.equal((await f.fetch(request(webhookPath))).status,503);
 assert.deepEqual(f.calls,[]);
});
test('exact billing paths select only the designated lane',async()=>{
 const f=fixture(gates);
 for(const p of [userPath,'/api/v1/billing/checkout/create','/api/v1/billing/checkout/resume','/api/v1/billing/reconcile']){
  assert.equal(await (await f.fetch(request(p))).text(),'user');
 }
 assert.equal(await (await f.fetch(request(webhookPath,front,'POST'))).text(),'provider');
 assert.deepEqual(f.calls,['user','user','user','user','provider']);
});
test('malformed billing paths and foreign hosts cannot fall through to base',async()=>{
 const f=fixture(gates);
 for(const p of ['/api/v1/billing/invoices/INVALID/status','/api/v1/billing/checkout/unknown','/api/v1/billing/reconcile/extra','/api/v1/billing/custom-quote/extra',webhookPath+'/extra']){
  assert.equal((await f.fetch(request(p))).status,503);
 }
 assert.equal((await f.fetch(request(userPath,front,'GET','https://foreign.example'))).status,503);
 assert.deepEqual(f.calls,[]);
});
test('legacy exact routes and unrelated capabilities preserve base dispatch',async()=>{
 for(const env of [{},gates]){
  const f=fixture(env);
  for(const p of ['/api/v1/billing?orgId=test','/api/v1/billing/custom-quote','/api/v1/capabilities','/health','/api/v1/auth/session']){
   assert.equal(await (await f.fetch(request(p))).text(),'base');
  }
  assert.deepEqual(f.calls,Array(5).fill('base'));
 }
});
test('selected handler errors remain closed without fallback or provider CORS',async()=>{
 let baseCalls=0;let userCalls=0;let providerCalls=0;
 const dispatch=createBillingCanonicalBoundary(gates,{
  user:async()=>{userCalls++;throw Error('private');},
  provider:async()=>{providerCalls++;throw Error('private');}
 });
 const base=async()=>{baseCalls++;return new Response('unexpected');};
 const u=await dispatch(request(userPath),base),p=await dispatch(request(webhookPath),base);
 assert.equal(u.status,503);assert.equal(p.status,503);
 assert.equal(u.headers.get('access-control-allow-origin'),front);
 assert.equal(p.headers.get('access-control-allow-origin'),null);
 assert.deepEqual(await p.json(),{error:'SERVICE_UNAVAILABLE'});
 assert.deepEqual([baseCalls,userCalls,providerCalls],[0,1,1]);
});
test('query, method and raw request identity remain with existing edge handlers',async()=>{
 const original=request(webhookPath+'?unexpected=1',front,'POST');
 const dispatch=createBillingCanonicalBoundary(gates,{
  user:async()=>{throw Error('unexpected');},
  provider:async(r)=>{assert.equal(r,original);return new Response(null,{status:405});}
 });
 assert.equal((await dispatch(original,async()=>{throw Error('unexpected');})).status,405);
});
