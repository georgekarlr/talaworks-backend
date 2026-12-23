import test from 'node:test';
import assert from 'node:assert/strict';
import {createHmac} from 'node:crypto';
import {createBillingProviderServing} from '../src/workers/billing-provider-serving.ts';

const url='https://synthetic.supabase.co',publishableKey='sb_publishable_synthetic';
const webhookSecret='synthetic-fixture-webhook-secret',ingressKey=new Uint8Array(32).fill(17),admissionKey=new Uint8Array(32).fill(29);
const invoice='12345678-1234-1234-1234-123456789abc';
const path='https://talaworks-api.ceintelly.com/api/v1/webhooks/paymongo';
const rpcPath=(name:string)=>url+'/rest/v1/rpc/'+name;
function fixture(overrides:Record<string,unknown>={}){
 const payment={status:'paid',amount:1200,currency:'PHP',livemode:true,paid_at:Math.floor(Date.now()/1000)-1,disputed:false,refunds:[],...overrides};
 return JSON.stringify({data:{id:'evt_fixture',type:'event',attributes:{type:'checkout_session.payment.paid',livemode:true,data:{id:'cs_fixture',type:'checkout_session',attributes:{reference_number:'tw-'+invoice,livemode:true,payments:[{id:'pay_fixture',type:'payment',attributes:payment}]}}}}});
}
function request(raw=fixture(),extra:Record<string,string>={},signed=raw,target=path){
 const t=Math.floor(Date.now()/1000);
 const signature=createHmac('sha256',webhookSecret).update(t+'.').update(signed).digest('hex');
 return new Request(target,{method:'POST',headers:{'content-type':'application/json','cf-connecting-ip':'192.0.2.10','paymongo-signature':'t='+t+',te=,li='+signature,...extra},body:raw});
}
function setup(options:{local?:boolean;admission?:unknown;receipt?:unknown;response?:()=>Response;fetchHook?:(input:string,init:RequestInit)=>Promise<Response>}={}){
 const calls:string[]=[],localKeys:string[]=[];
 const serving=createBillingProviderServing({
  ingress:{url,publishableKey,merchantReference:'fixture-merchant',webhookSecret,ingressKey},admissionKey,
  edgeLimiter:{async limit({key}){localKeys.push(key);return {success:options.local??true};}},
  rpcHttp:async(input,init)=>{
   const target=String(input);calls.push(target);
   assert.equal(init?.method,'POST');assert.equal(init?.redirect,'manual');assert.equal(init?.cache,'no-store');
   assert.deepEqual(Array.from(new Headers(init?.headers).keys()),['apikey','content-type']);
   assert.equal(new Headers(init?.headers).get('apikey'),publishableKey);
   const payload=JSON.parse(String(init?.body));
   const admission=target===rpcPath('tw_billing_provider_admit_v1');
   assert.ok(admission||target===rpcPath('tw_payment_confirmed_event_v4'));
   const domain=admission?'talaworks-billing-provider-admission-v1':'talaworks-payment-ingress-v4';
   assert.equal(payload.p_signature,createHmac('sha256',admission?admissionKey:ingressKey).update(domain+'\n'+payload.p_envelope).digest('hex'));
   const evidence=JSON.parse(payload.p_envelope);
   if(admission){assert.deepEqual(Object.keys(evidence).sort(),['expiresAt','nonce','version']);return Response.json(options.admission===undefined?true:options.admission);}
   assert.equal(evidence.invoiceId,invoice);assert.equal(evidence.paidMinor,1200);assert.equal(evidence.live,true);
   assert.equal(evidence.merchantReference,'fixture-merchant');assert.equal(evidence.eventId,'evt_fixture');
   assert.ok(!('payments' in evidence));
   if(options.fetchHook)return options.fetchHook(target,init!);
   return options.response?.()??Response.json(options.receipt===undefined?invoice:options.receipt);
  }
 });
 return {serving,calls,localKeys};
}
async function check(response:Response,status:number,accepted?:boolean){
 assert.equal(response.status,status);assert.equal(response.headers.get('cache-control'),'no-store');assert.equal(response.headers.get('access-control-allow-origin'),null);
 if(accepted!==undefined)assert.deepEqual(await response.json(),{accepted});else await response.arrayBuffer();
}
test('original signed bytes, isolated admission and exact settlement',async()=>{
 const {serving,calls,localKeys}=setup();
 const raw=' \n'+fixture()+'\n';
 await check(await serving.dispatch(request(raw)),200,true);
 assert.deepEqual(calls,[rpcPath('tw_billing_provider_admit_v1'),rpcPath('tw_payment_confirmed_event_v4')]);
 assert.deepEqual(localKeys,['billing-provider:192.0.2.10']);
});
test('invalid signature and missing or disputed/refunded evidence never reach SQL admission',async()=>{
 const {serving,calls}=setup();
 for(const input of [request(fixture(),{},fixture({amount:1300})),request(fixture({disputed:undefined})),request(fixture({refunds:undefined})),request(fixture({disputed:true})),request(fixture({refunds:[{}]}))])await check(await serving.dispatch(input),400,false);
 assert.deepEqual(calls,[]);
});
test('provider local and global denials fail closed without settlement',async()=>{
 const local=setup({local:false});await check(await local.serving.dispatch(request()),429);assert.deepEqual(local.calls,[]);
 for(const [admission,status] of [[false,429],[null,503]] as const){
  const g=setup({admission});await check(await g.serving.dispatch(request()),status,false);assert.deepEqual(g.calls,[rpcPath('tw_billing_provider_admit_v1')]);
 }
});
test('no browser origin, bearer, alternate route or wrong method',async()=>{
 const {serving,calls}=setup();
 await check(await serving.dispatch(request(fixture(),{origin:'https://talaworks.ceintelly.com'})),403);
 await check(await serving.dispatch(request(fixture(),{authorization:'Bearer x.y.z'})),403);
 await check(await serving.dispatch(request(fixture(),{cookie:'session=x'})),403);
 await check(await serving.dispatch(request(fixture(),{},fixture(),path+'/extra')),503);
 await check(await serving.dispatch(new Request(path)),405);
 assert.deepEqual(calls,[]);
});
test('unexpected settlement receipt, redirects and encoded response are unconfirmed',async()=>{
 for(const opts of [{receipt:'wrong'},{response:()=>Response.redirect('https://other.invalid/')},{response:()=>Response.json(invoice,{headers:{'content-encoding':'gzip'}})}]){
  const {serving,calls}=setup(opts);await check(await serving.dispatch(request()),503,false);assert.equal(calls.length,2);
 }
});
test('exact repeated delivery makes one settlement call per delivery, no local retries',async()=>{
 const {serving,calls}=setup();const raw=fixture();
 await check(await serving.dispatch(request(raw)),200,true);await check(await serving.dispatch(request(raw)),200,true);
 assert.deepEqual(calls,[rpcPath('tw_billing_provider_admit_v1'),rpcPath('tw_payment_confirmed_event_v4'),rpcPath('tw_billing_provider_admit_v1'),rpcPath('tw_payment_confirmed_event_v4')]);
});
test('admission and settlement keys must be distinct',()=>{
 assert.throws(()=>createBillingProviderServing({ingress:{url,publishableKey,merchantReference:'fixture',webhookSecret,ingressKey},admissionKey:ingressKey,edgeLimiter:{async limit(){return {success:true};}},rpcHttp:async()=>Response.json(true)}));
});

test('oversized body and stale signature cannot reach global admission',async()=>{
 const {serving,calls}=setup();
 const large=' '.repeat(262145);
 await check(await serving.dispatch(request(large)),400,false);
 const raw=fixture(),t=Math.floor(Date.now()/1000)-301;
 const sig=createHmac('sha256',webhookSecret).update(t+'.').update(raw).digest('hex');
 await check(await serving.dispatch(request(raw,{'paymongo-signature':'t='+t+',te=,li='+sig})),400,false);
 assert.deepEqual(calls,[]);
});
test('oversized settlement reply and unknown acknowledgement never succeed or retry',async()=>{
 const {serving,calls}=setup({response:()=>Response.json('x'.repeat(5000))});
 await check(await serving.dispatch(request()),503,false);
 assert.equal(calls.length,2);
});
test('abort while awaiting settlement returns unconfirmed without retry',async()=>{
 const controller=new AbortController();
 let entered!:()=>void;
 const started=new Promise<void>(resolve=>{entered=resolve;});
 const {serving,calls}=setup({fetchHook:async()=>{
  entered();
  return new Promise<Response>(()=>{});
 }});
 const result=serving.dispatch(new Request(request(),{signal:controller.signal}));
 await started;controller.abort();
 const response=await result;
 // The edge may fail while projecting the aborted ingress response.
 assert.equal(response.status,503);
 assert.equal(response.headers.get('cache-control'),'no-store');
 await response.arrayBuffer();
 assert.equal(calls.length,2);
});
