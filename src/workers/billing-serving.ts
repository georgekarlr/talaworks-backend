// Inactive F.3 composition: real user services only. No production mount,
// environment binding parser, webhook registration, or provider operation
// on construction. All ports are server-owned; never expose this factory
// or an arbitrary outbound proxy to a client.
import {createGateway,type OnlineConfig} from '../http/gateway.ts';
import {createBillingUserTransport} from '../billing/billing-user-transport.ts';
import {machineJsonRequest} from '../storage/machine-json-response.ts';
import {collectStorageResponse} from './storage-response.ts';
import {createBillingEdgeDispatcher} from './billing-edge-policy.ts';
import {billingRoute} from './billing-routes.ts';

const fail=():never=>{throw Error('BILLING_SERVING_UNAVAILABLE');};
type BillingConfig=Parameters<typeof createBillingUserTransport>[0];
type Limiter=Readonly<{limit:(input:{key:string})=>Promise<{success:boolean}>}>;
type Config=Readonly<{base:OnlineConfig;billing:BillingConfig;edgeLimiter:Limiter;identityHttp:typeof fetch;rpcHttp:typeof fetch;providerHttp:typeof fetch}>;
type Action='status'|'create'|'resume'|'reconcile';
type Lane='identity'|'rpc'|'provider';
const rpcPrefix='/rest/v1/rpc/';
const allowedRpc:Readonly<Record<Action,readonly string[]>>=Object.freeze({
 status:['tw_billing_status_v1'],
 create:['tw_billing_checkout_claim_v1','tw_billing_checkout_observe_v1','tw_billing_checkout_finish_v1'],
 resume:['tw_billing_checkout_resume_v1','tw_billing_checkout_finish_v1'],
 reconcile:['tw_billing_status_v1','tw_billing_reconcile_open_v1','tw_billing_reconcile_settle_v1']
});
const providerOrigin='https://api.paymongo.com';
const providerCreate='/v2/checkout_sessions';
const providerRetrieve=/^\/v1\/checkout_sessions\/cs_[A-Za-z0-9_-]{1,150}$/;
const tokenPattern=/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const enc=new TextEncoder();

async function bounded<T>(work:()=>Promise<T>,signal:AbortSignal,discard?:(result:T)=>void):Promise<T>{
 if(signal.aborted)return fail();
 let stop=()=>{};
 const aborted=new Promise<never>((_,reject)=>{stop=()=>reject(Error('BILLING_SERVING_UNAVAILABLE'));});
 signal.addEventListener('abort',stop,{once:true});
 try{
  if(signal.aborted)return fail();
  const pending=Promise.resolve().then(()=>{if(signal.aborted)return fail();return work();}).then(value=>{
   if(signal.aborted){discard?.(value);return fail();}return value;
  });
  return await Promise.race([pending,aborted]);
 }finally{signal.removeEventListener('abort',stop);}
}

export function createBillingServing(config:Config){
 const base=Object.freeze({...config.base}),b=config.billing;
 if(!b||base.url!==b.url||base.publishableKey!==b.publishableKey||base.allowedOrigin!=='https://talaworks.ceintelly.com'||
 !/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(b.url)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(b.publishableKey)||
 !(b.proofKey instanceof Uint8Array)||b.proofKey.length!==32||b.proofKey.every(x=>x===0)||
 typeof b.providerKey!=='string'||!/^sk_live_[A-Za-z0-9_-]{8,256}$/.test(b.providerKey)||
 typeof config.edgeLimiter?.limit!=='function'||typeof config.identityHttp!=='function'||typeof config.rpcHttp!=='function'||typeof config.providerHttp!=='function')return fail();
 const {identityHttp,rpcHttp,providerHttp,edgeLimiter}=config;
 const billing=Object.freeze({...b,proofKey:new Uint8Array(b.proofKey),paymentMethods:b.paymentMethods===undefined?undefined:Object.freeze([...b.paymentMethods])});
 const copy=new Uint8Array(billing.proofKey);
 const admissionKey=crypto.subtle.importKey('raw',copy,{name:'HMAC',hash:'SHA-256'},false,['sign']).finally(()=>copy.fill(0));
 const providerAuth='Basic '+btoa(billing.providerKey+':');
 const admit:Parameters<typeof createBillingEdgeDispatcher>[0]['admit']=async input=>{
  // F.4 owns webhook admission and composition; no provider route here.
  if(input.kind!=='user'||input.action==='webhook')return 'unavailable';
  const signal=AbortSignal.any([input.signal,AbortSignal.timeout(10000)]);
  try{
   const edge=await bounded(()=>edgeLimiter.limit({key:'billing:'+input.edgeIp}),signal);
   if(edge?.success===false)return 'limited';
   if(edge?.success!==true)return 'unavailable';
   const lane=input.action==='status'?'status':'operation';
   const p_envelope=JSON.stringify({version:1,lane,expiresAt:Math.floor(Date.now()/1000)+30,nonce:crypto.randomUUID()});
   const mac=await crypto.subtle.sign('HMAC',await admissionKey,enc.encode('talaworks-billing-edge-v1\n'+p_envelope));
   const p_signature=Array.from(new Uint8Array(mac),v=>v.toString(16).padStart(2,'0')).join('');
   if(signal.aborted)return 'unavailable';
   const result=await machineJsonRequest(rpcHttp,billing.url+rpcPrefix+'tw_billing_edge_admit_v1',{method:'POST',headers:{apikey:billing.publishableKey,'content-type':'application/json'},body:JSON.stringify({p_envelope,p_signature})},1024,signal);
   return result===true?'allowed':result===false?'limited':'unavailable';
  }catch{return 'unavailable';}
 };
 async function execute(action:Action,token:string,invoiceId:string,signal:AbortSignal){
  if(!tokenPattern.test(token)||token.length>8192||signal.aborted)return fail();
  // Hard lifetime is independent of browser disconnect, solely to allow the
  // record-only observation of an already returned provider session ID.
  // No new provider work, binding or settlement after request cancellation.
  const lifetime=AbortSignal.timeout(100000);
  let live=true,calls=0,pending=false,failed=false,created=false,read=false;
  const authorization='Bearer '+token;
  function transport(lane:Lane,http:typeof fetch):typeof fetch{
   return async(input,init)=>{
    let response:Response|undefined,entered=false;
    try{
     if(!live||failed||lifetime.aborted||pending||++calls>12||typeof input!=='string'||!init||init.redirect!=='manual'||init.cache!=='no-store')return fail();
     const u=new URL(input),method=init.method??'GET',h=new Headers(init.headers);
     if(u.protocol!=='https:'||u.username||u.password||u.port||u.search||u.hash||h.has('cookie'))return fail();
     const rpc=u.pathname.startsWith(rpcPrefix)?u.pathname.slice(rpcPrefix.length):'';
     const observation=lane==='rpc'&&action==='create'&&rpc==='tw_billing_checkout_observe_v1'&&created;
     if(signal.aborted&&!observation)return fail();
     let max:number;
     if(lane==='identity'){
      if(u.origin!==billing.url||h.get('apikey')!==billing.publishableKey||h.get('authorization')!==authorization||
       !(method==='GET'&&u.pathname==='/auth/v1/user'&&init.body===undefined||method==='POST'&&rpc==='tw_c2_session'&&init.body==='{}'))return fail();
      max=262144;
     }else if(lane==='rpc'){
      if(u.origin!==billing.url||method!=='POST'||!allowedRpc[action].includes(rpc)||h.get('apikey')!==billing.publishableKey||h.get('authorization')!==authorization||
       typeof init.body!=='string'||enc.encode(init.body).length>8192)return fail();
      max=4096;
     }else{
      if(action==='status'||u.origin!==providerOrigin||h.get('authorization')!==providerAuth||h.has('apikey'))return fail();
      if(method==='POST'&&action==='create'&&u.pathname===providerCreate&&!created&&!read&&typeof init.body==='string'&&enc.encode(init.body).length<=8192)created=true;
      else if(method==='GET'&&providerRetrieve.test(u.pathname)&&!read&&init.body===undefined&&(action!=='create'||created))read=true;
      else return fail();
      max=131072;
     }
     pending=true;entered=true;
     const deadline=AbortSignal.any([lifetime,AbortSignal.timeout(lane==='provider'?15000:10000),...(observation?[]:[signal]),...(init.signal?[init.signal]:[])]);
     response=await bounded(()=>http(input,{...init,signal:deadline,redirect:'manual',cache:'no-store'}),deadline,r=>{void r.body?.cancel().catch(()=>{});});
     if(response.status<200||response.status>=300&&response.status<400||response.status>=500||response.headers.has('content-encoding'))return fail();
     const length=response.headers.get('content-length');
     if(length!==null&&(!/^(0|[1-9][0-9]{0,8})$/.test(length)||Number(length)>max))return fail();
     const bytes=await collectStorageResponse(response,max,length===null?null:Number(length),deadline);
     if(!live||deadline.aborted)return fail();
     const headers=new Headers(response.headers);headers.set('content-length',String(bytes.length));
     return new Response(response.status===204||response.status===205?null:bytes,{status:response.status,headers});
    }catch{failed=true;void response?.body?.cancel().catch(()=>{});return fail();}
    finally{if(entered)pending=false;}
   };
  }
  try{
   const verify=createGateway(base,transport('identity',identityHttp)).verifiedTransferActor;
   const service=createBillingUserTransport(billing,verify,transport('rpc',rpcHttp),transport('provider',providerHttp));
   const op=action==='create'?service.createCheckout:action==='resume'?service.resumeCheckout:action==='reconcile'?service.reconcile:service.status;
   const result=await op(token,invoiceId,signal);
   if(failed||pending||signal.aborted||lifetime.aborted)return fail();
   return result;
  }finally{live=false;}
 }
 const edge=createBillingEdgeDispatcher({
  admit,status:(t,i,s)=>execute('status',t,i,s),create:(t,i,s)=>execute('create',t,i,s),
  resume:(t,i,s)=>execute('resume',t,i,s),reconcile:(t,i,s)=>execute('reconcile',t,i,s),
  webhook:async()=>Response.json({accepted:false},{status:503,headers:{'cache-control':'no-store'}})
 });
 return Object.freeze({async dispatch(request:Request){
  if(billingRoute(new URL(request.url).pathname)?.kind!=='user')return Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
  return edge(request);
 }});
}
