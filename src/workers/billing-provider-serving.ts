// Inactive F.4 candidate. No canonical mount, secret loading, or provider
// network access. Shared admission occurs only after raw event authentication.
import {createPaymentWebhookIngress} from '../billing/payment-webhook-ingress.ts';
import {machineJsonRequest} from '../storage/machine-json-response.ts';
import {createBillingEdgeDispatcher} from './billing-edge-policy.ts';
import {billingRoute} from './billing-routes.ts';

type IngressConfig=Parameters<typeof createPaymentWebhookIngress>[0];
type Limiter=Readonly<{limit:(input:{key:string})=>Promise<{success:boolean}>}>;
type Config=Readonly<{ingress:IngressConfig;admissionKey:Uint8Array;edgeLimiter:Limiter;rpcHttp:typeof fetch}>;
type Decision='allowed'|'limited'|'unavailable';
const fail=():never=>{throw Error('BILLING_PROVIDER_UNAVAILABLE');};
const enc=new TextEncoder();
const admitRpc='tw_billing_provider_admit_v1';
const settleRpc='tw_payment_confirmed_event_v4';

function validKey(k:unknown):k is Uint8Array{return k instanceof Uint8Array&&k.length===32&&k.some(x=>x!==0);}
function exactRpc(http:typeof fetch,origin:string,apikey:string,rpc:string):typeof fetch{
 let used=false;
 return async(input,init)=>{
  if(used||input!==origin+'/rest/v1/rpc/'+rpc||init?.method!=='POST'||init.redirect!=='manual'||init.cache!=='no-store'||!init.signal||init.signal.aborted||typeof init.body!=='string'||enc.encode(init.body).length>8192)return fail();
  const h=new Headers(init.headers);
  if(h.get('apikey')!==apikey||h.get('content-type')!=='application/json'||Array.from(h.keys()).some(k=>k!=='apikey'&&k!=='content-type'))return fail();
  const body=JSON.parse(init.body);
  if(!body||Object.keys(body).sort().join(',')!=='p_envelope,p_signature'||typeof body.p_envelope!=='string'||typeof body.p_signature!=='string'||!/^[a-f0-9]{64}$/.test(body.p_signature))return fail();
  used=true;
  const response=await http(input,{...init,headers:h,redirect:'manual',cache:'no-store'});
  if(response.redirected||response.headers.has('content-encoding')||response.status!==200){void response.body?.cancel().catch(()=>{});return fail();}
  return response;
 };
}

async function localDecision(limiter:Limiter,ip:string,outer:AbortSignal):Promise<Decision>{
 const signal=AbortSignal.any([outer,AbortSignal.timeout(2000)]);
 if(signal.aborted)return 'unavailable';
 let abort=()=>{};
 try{
  const cancelled=new Promise<never>((_,reject)=>{abort=()=>reject(Error('BILLING_PROVIDER_UNAVAILABLE'));});
  signal.addEventListener('abort',abort,{once:true});
  if(signal.aborted)return 'unavailable';
  const result=await Promise.race([Promise.resolve().then(()=>{if(signal.aborted)return fail();return limiter.limit({key:'billing-provider:'+ip});}),cancelled]);
  if(signal.aborted)return 'unavailable';
  return result?.success===true?'allowed':result?.success===false?'limited':'unavailable';
 }catch{return 'unavailable';}finally{signal.removeEventListener('abort',abort);}
}

export function createBillingProviderServing(config:Config){
 const source=config?.ingress;
 if(!source||!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(source.url)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(source.publishableKey)||
 !validKey(source.ingressKey)||!validKey(config.admissionKey)||source.ingressKey.every((x,i)=>x===config.admissionKey[i])||
 typeof config.edgeLimiter?.limit!=='function'||typeof config.rpcHttp!=='function')return fail();
 const ingress=Object.freeze({...source,ingressKey:new Uint8Array(source.ingressKey)}),{rpcHttp,edgeLimiter}=config;
 const copy=new Uint8Array(config.admissionKey);
 const key=crypto.subtle.importKey('raw',copy,{name:'HMAC',hash:'SHA-256'},false,['sign']).finally(()=>copy.fill(0));
 async function sharedAdmission(outer:AbortSignal):Promise<Decision>{
  const signal=AbortSignal.any([outer,AbortSignal.timeout(5000)]);
  try{
   if(signal.aborted)return 'unavailable';
   const p_envelope=JSON.stringify({version:1,expiresAt:Math.floor(Date.now()/1000)+30,nonce:crypto.randomUUID()});
   const mac=await crypto.subtle.sign('HMAC',await key,enc.encode('talaworks-billing-provider-admission-v1\n'+p_envelope));
   const p_signature=Array.from(new Uint8Array(mac),x=>x.toString(16).padStart(2,'0')).join('');
   if(signal.aborted)return 'unavailable';
   const result=await machineJsonRequest(exactRpc(rpcHttp,ingress.url,ingress.publishableKey,admitRpc),ingress.url+'/rest/v1/rpc/'+admitRpc,{method:'POST',headers:{apikey:ingress.publishableKey,'content-type':'application/json'},body:JSON.stringify({p_envelope,p_signature})},1024,signal);
   return result===true?'allowed':result===false?'limited':'unavailable';
  }catch{return 'unavailable';}
 }
 const edge=createBillingEdgeDispatcher({
  admit:async input=>input.kind==='provider'&&input.action==='webhook'?localDecision(edgeLimiter,input.edgeIp,input.signal):'unavailable',
  status:async()=>fail(),create:async()=>fail(),resume:async()=>fail(),reconcile:async()=>fail(),
  webhook:async request=>{
   const handler=createPaymentWebhookIngress(ingress,exactRpc(rpcHttp,ingress.url,ingress.publishableKey,settleRpc),{requireExplicitRefundDisputeEvidence:true,admitAuthenticated:sharedAdmission});
   return handler(request);
  }
 });
 return Object.freeze({async dispatch(request:Request){
  if(billingRoute(new URL(request.url).pathname)?.kind!=='provider')return Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
  return edge(request);
 }});
}
