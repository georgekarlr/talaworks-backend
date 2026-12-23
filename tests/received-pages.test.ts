import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {createApp} from '../src/http/app.ts';
import {assertStorageFreeCapabilities} from '../src/workers/worker-capability-contract.ts';
import {dispatchDirectApi,API_ORIGIN} from '../src/workers/direct-api-policy.ts';

const org='20000000-0000-4000-8000-000000000001',after='30000000-0000-4000-8000-000000000002';
const path='/organizations/'+org+'/data-received-pages';
const authorization='Bearer test-only-session-token';
type Features={
 receivedClosureEnabled?:boolean;
 receivedPagesEnabled?:boolean;
 dataProcessingEnabled?:boolean;
 applicantPagesEnabled?:boolean;
 dataIntakeEnabled?:boolean;
 repeatStatusEnabled?:boolean;
 receiptLookupEnabled?:boolean;
};
async function fixture(t:TestContext,features:Features){
 const calls:unknown[]=[];
 const server=createApp({url:'https://fixture.invalid',publishableKey:'sb_publishable_test',
   groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,dataProcessingEnabled:true,...features},async(input,init)=>{
    const url=String(input);
    assert.equal(new Headers(init?.headers).get('authorization'),authorization);
    if(url.endsWith('/auth/v1/user'))return Response.json({id:org,email:'staff@example.invalid',email_confirmed_at:'2026-01-01'});
    assert.equal(init?.method,'POST');
    calls.push([new URL(url).pathname,JSON.parse(String(init.body))]);
    return Response.json({items:[],nextAfter:null});
 });
 server.listen(0,'127.0.0.1');
 t.after(()=>{server.close()});
 await once(server,'listening');
 const address=server.address();
 assert.ok(address&&typeof address==='object');
 const base='http://127.0.0.1:'+address.port+'/api/v1';
 const request=(route:string,method='GET',auth=true)=>fetch(base+route,{method,headers:auth?{authorization}:{}});
 return {calls,request,base};
}

test('staff pages use the session and only send a validated organization and optional boundary',async t=>{
 const {request,calls}=await fixture(t,{receivedPagesEnabled:true});
 const caps=await (await request('/capabilities')).json();
 assert.equal(caps.capabilities.receivedPages,true);
 assertStorageFreeCapabilities(caps);
 assert.throws(()=>assertStorageFreeCapabilities({...caps,capabilities:{...caps.capabilities,dataProcessing:false}}));
 for(const suffix of ['', '/'+after]){
  const result=await request(path+suffix);
  assert.equal(result.status,200);
  assert.equal(result.headers.get('cache-control'),'no-store');
  assert.deepEqual(await result.json(),{items:[],nextAfter:null});
 }
 assert.equal((await request(path,'GET',false)).status,401);
 assert.equal((await request(path+'?limit=1')).status,400);
 assert.equal((await request(path+'/invalid')).status,400);
 assert.equal((await request(path,'POST')).status,405);
 assert.deepEqual(calls,[null,after].map(p_after=>['/rest/v1/rpc/tw_d1_received_page',{p_org:org,p_after}]));
});

test('disabled pages or processing never advertise paging or call the new RPC',async t=>{
 for(const [enabled,processing] of [[undefined,true],[true,false]] as const){
  const {request,calls}=await fixture(t,{receivedPagesEnabled:enabled,dataProcessingEnabled:processing});
  assert.equal((await (await request('/capabilities')).json()).capabilities.receivedPages,undefined);
  assert.equal((await request(path)).status,503);
  assert.deepEqual(calls,[]);
  if(processing){
   assert.equal((await request('/organizations/'+org+'/data-received')).status,200);
   assert.deepEqual(calls,[['/rest/v1/rpc/tw_d1_received',{p_org:org}]]);
  }
 }
});

test('Worker requires the full review chain for both page routes',async()=>{
 const origin='https://talaworks.ceintelly.com';
 const flags=['API','PUBLIC_API','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','RECEIVED_PAGES'];
 const env=Object.fromEntries(flags.map(f=>['TALAWORKS_WORKER_'+f+'_REVIEWED','true']));
 const check=(route:string,config:Record<string,string>,method='GET')=>dispatchDirectApi(
  new Request(API_ORIGIN+'/api/v1'+route,{method:'OPTIONS',headers:{origin,'access-control-request-method':method,
   'access-control-request-headers':'authorization, content-type, x-talaworks-contract'}}),
  config,origin,async()=>assert.fail('Preflight must not dispatch'));
 for(const route of [path,path+'/'+after]){
  assert.equal((await check(route,env)).status,204);
  assert.notEqual((await check(route,env,'POST')).status,204);
  for(const key of Object.keys(env))assert.notEqual((await check(route,{...env,[key]:'false'})).status,204,key);
 }
});

const mine='/data-submission-pages',activity='/data-intake/'+org+'/'+after+'/my-activity';
test('applicant reads use the signed-in account and do not depend on staff processing',async t=>{
 const {request,calls}=await fixture(t,{dataProcessingEnabled:false,applicantPagesEnabled:true});
 const caps=await (await request('/capabilities')).json();
 assertStorageFreeCapabilities(caps);
 assert.equal(caps.capabilities.applicantPages,true);
 assert.equal(caps.capabilities.receivedPages,undefined);
 assert.throws(()=>assertStorageFreeCapabilities({...caps,capabilities:{...caps.capabilities,dataIntake:false}}));
 for(const route of [mine,mine+'/'+after,activity]){
  const result=await request(route);
  assert.equal(result.status,200);
  assert.equal(result.headers.get('cache-control'),'no-store');
  assert.equal((await request(route,'GET',false)).status,401);
  assert.equal((await request(route+'?applicant='+org)).status,400);
  assert.equal((await request(route,'POST')).status,405);
 }
 assert.equal((await request(mine+'/invalid')).status,400);
 assert.equal((await request(activity.replace(org,'invalid'))).status,400);
 assert.deepEqual(calls,[
  ['/rest/v1/rpc/tw_d1_my_page',{p_after:null}],
  ['/rest/v1/rpc/tw_d1_my_page',{p_after:after}],
  ['/rest/v1/rpc/tw_d1_my_activity',{p_org:org,p_group:after}]
 ]);
});
test('applicant paging defaults off and requires intake even with explicit review',async t=>{
 for(const [enabled,intake] of [[false,true],[true,false]]){
  const {request,calls}=await fixture(t,{receivedPagesEnabled:true,applicantPagesEnabled:enabled,dataIntakeEnabled:intake});
  assert.equal((await (await request('/capabilities')).json()).capabilities.applicantPages,undefined);
  for(const route of [mine,activity])assert.equal((await request(route)).status,503);
  assert.deepEqual(calls,[]);
  if(intake)assert.equal((await request('/data-submissions')).status,200);
 }
});

const repeat='/data-intake/'+org+'/'+after+'/my-repeat-status';
test('repeat status needs applicant activity, processing and separate review',async t=>{
 for(const disabled of ['applicantPagesEnabled','dataProcessingEnabled','dataIntakeEnabled','repeatStatusEnabled']){
  const {request,calls}=await fixture(t,{applicantPagesEnabled:true,repeatStatusEnabled:true,[disabled]:false});
  assert.equal((await (await request('/capabilities')).json()).capabilities.repeatStatus,undefined);
  assert.equal((await request(repeat)).status,503);
  assert.deepEqual(calls,[]);
 }
});

test('repeat status forwards just the signed-in request and group scope',async t=>{
 const {request,calls}=await fixture(t,{applicantPagesEnabled:true,repeatStatusEnabled:true});
 const caps=await (await request('/capabilities')).json();
 assert.equal(caps.capabilities.repeatStatus,true);
 assertStorageFreeCapabilities(caps);
 for(const key of ['applicantPages','dataProcessing']){
  const flags={...caps.capabilities};
  delete flags[key];
  assert.throws(()=>assertStorageFreeCapabilities({...caps,capabilities:flags}));
 }
 assert.equal((await request(repeat,'GET',false)).status,401);
 assert.equal((await request(repeat+'?applicant='+org)).status,400);
 assert.equal((await request(repeat,'POST')).status,405);
 assert.equal((await request(repeat.replace(after,'invalid'))).status,400);
 const r=await request(repeat);
 assert.equal(r.status,200);
 assert.equal(r.headers.get('cache-control'),'no-store');
 assert.deepEqual(calls,[['/rest/v1/rpc/tw_d1_my_repeat_status',{p_org:org,p_group:after}]]);
});

const personalLookup='/data-receipt-lookup',staffLookup='/organizations/'+org+personalLookup;
const receiptId='70000000-0000-4000-8000-000000000201';
function lookup(url:string,input:unknown={receiptId},auth=true){
 return fetch(url,{method:'POST',headers:{'content-type':'application/json',...(auth?{authorization}:{})},body:JSON.stringify(input)});
}
test('receipt lookup accepts only the exact receipt, with staff scope from the route',async t=>{
 const {request,base,calls}=await fixture(t,{receiptLookupEnabled:true});
 const caps=await (await request('/capabilities')).json();
 assert.equal(caps.capabilities.receiptLookup,true);
 assertStorageFreeCapabilities(caps);
 assert.throws(()=>assertStorageFreeCapabilities({...caps,capabilities:{...caps.capabilities,dataIntake:false}}));
 for(const route of [personalLookup,staffLookup]){
  assert.equal((await request(route)).status,405);
  assert.equal((await request(route,'POST')).status,415);
  assert.equal((await lookup(base+route,{},false)).status,401);
  assert.equal((await lookup(base+route+'?q=invalid')).status,400);
  for(const body of [{},{receiptId:'short'},{receiptId:null},{receiptId,organizationId:org},{receiptId,applicantId:after}]){
   assert.equal((await lookup(base+route,body)).status,400);
  }
  const result=await lookup(base+route);
  assert.equal(result.status,200);
  assert.equal(result.headers.get('cache-control'),'no-store');
 }
 assert.equal((await lookup(base+staffLookup.replace(org,'bad'))).status,400);
 assert.deepEqual(calls,[null,org].map(p_org=>['/rest/v1/rpc/tw_d1_receipt_lookup',{p_receipt:receiptId,p_org}]));
});

test('receipt lookup defaults off and staff lookup additionally requires processing',async t=>{
 for(const features of [{},{receiptLookupEnabled:true,dataIntakeEnabled:false}]){
  const {request,base,calls}=await fixture(t,features);
  assert.equal((await (await request('/capabilities')).json()).capabilities.receiptLookup,undefined);
  for(const route of [personalLookup,staffLookup])assert.equal((await lookup(base+route)).status,503);
  assert.deepEqual(calls,[]);
 }
 const {base,calls}=await fixture(t,{receiptLookupEnabled:true,dataProcessingEnabled:false});
 assert.equal((await lookup(base+staffLookup)).status,503);
 assert.equal((await lookup(base+personalLookup)).status,200);
 assert.deepEqual(calls,[['/rest/v1/rpc/tw_d1_receipt_lookup',{p_receipt:receiptId,p_org:null}]]);
});

const closureAccept='application/json;profile=talaworks-closure-v1, application/json';
test('only opted-in staff lists use the closure projection and authorized cursor',async t=>{
 const {base,calls}=await fixture(t,{receivedPagesEnabled:true,receivedClosureEnabled:true});
 const headers={authorization,accept:closureAccept};
 const list='/organizations/'+org+'/data-received';
 for(const [url,p_paged,p_after] of [[list,false,null],[path,true,null],[path+'/'+after,true,after]] as const){
  const response=await fetch(base+url,{headers});
  assert.equal(response.status,200);
  assert.equal(response.headers.get('cache-control'),'no-store');
  assert.deepEqual(calls.at(-1),['/rest/v1/rpc/tw_d2_received_closure',{p_org:org,p_paged,p_after}]);
 }
 assert.equal((await fetch(base+path,{headers:{accept:closureAccept}})).status,401);
 assert.equal((await fetch(base+path+'?org='+org,{headers})).status,400);
 assert.equal((await fetch(base+path+'/bad',{headers})).status,400);
 assert.equal(calls.length,3);
});
test('disabled profile and old clients retain the existing read contract',async t=>{
 for(const enabled of [false,true]){
  const {base,calls}=await fixture(t,{receivedClosureEnabled:enabled,receivedPagesEnabled:true});
  for(const accept of enabled?['application/json','*/*']: [closureAccept]){
   assert.equal((await fetch(base+path,{headers:{authorization,accept}})).status,200);
   assert.deepEqual(calls.at(-1),['/rest/v1/rpc/tw_d1_received_page',{p_org:org,p_after:null}]);
  }
 }
});
test('closure preference cannot override processing or paging gates',async t=>{
 for(const disabled of ['dataProcessingEnabled','receivedPagesEnabled']){
  const {base,calls}=await fixture(t,{receivedClosureEnabled:true,receivedPagesEnabled:true,[disabled]:false});
  assert.equal((await fetch(base+path,{headers:{authorization,accept:closureAccept}})).status,503);
  assert.equal(calls.length,0);
 }
});
test('direct Worker forwards only the exact reviewed preference for staff lists',async()=>{
 const origin='https://talaworks.ceintelly.com';
 const gates=['API','PUBLIC_API','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','RECEIVED_PAGES'];
 const base=Object.fromEntries(gates.map(g=>['TALAWORKS_WORKER_'+g+'_REVIEWED','true']));
 const list='/organizations/'+org+'/data-received';
 for(const [url,accept,enabled,expected] of [[path,closureAccept,true,closureAccept],
  [list,closureAccept,true,closureAccept],[path+'/'+after,closureAccept,true,closureAccept],
  [list,closureAccept,false,null],[path,'text/html',true,null],[list+'/'+org+'/'+after,closureAccept,true,null]] as const){
  const request=new Request(API_ORIGIN+'/api/v1'+url,{headers:{origin,accept,authorization,'cf-connecting-ip':'192.0.2.1'}});
  const env={...base,TALAWORKS_WORKER_RECEIVED_CLOSURE_REVIEWED:String(enabled),
   TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})}};
  const result=await dispatchDirectApi(request,env,origin,async req=>{
   assert.equal(req.headers.get('accept'),expected);
   return Response.json({});
  });
  assert.equal(result.status,200);
 }
});
