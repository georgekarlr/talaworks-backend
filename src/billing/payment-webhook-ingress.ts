// Inactive, exact webhook handler. No checkout creation or merchant login.
// Authenticated raw provider event -> signed redacted evidence -> one SQL RPC.
import {createPaymongoEventAuthenticator} from './paymongo-paid-event.ts';
import {machineJsonRequest} from '../storage/machine-json-response.ts';
import {collectStorageResponse} from '../workers/storage-response.ts';
const fail=():never=>{throw Error('PAYMENT_INGRESS_UNAVAILABLE');};
export const PAYMENT_WEBHOOK_PATH='/api/v1/webhooks/paymongo';
type Config=Readonly<{url:string;publishableKey:string;merchantReference:string;webhookSecret:string;ingressKey:Uint8Array}>;
type Policy=Readonly<{requireExplicitRefundDisputeEvidence?:boolean;admitAuthenticated?:(signal:AbortSignal)=>Promise<'allowed'|'limited'|'unavailable'>}>;
export function createPaymentWebhookIngress(config:Config,http:typeof fetch,policy:Policy={}){
 const strict=policy.requireExplicitRefundDisputeEvidence===true,admit=policy.admitAuthenticated;
 if(admit!==undefined&&typeof admit!=='function')return fail();
 if(!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(config.url)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(config.publishableKey)||!(config.ingressKey instanceof Uint8Array)||config.ingressKey.length!==32||config.ingressKey.every(x=>x===0)||typeof http!=='function')return fail();
 const authenticate=createPaymongoEventAuthenticator({webhookSecret:config.webhookSecret,merchantReference:config.merchantReference,live:true,requireExplicitRefundDisputeEvidence:strict});
 const copy=new Uint8Array(config.ingressKey),key=crypto.subtle.importKey('raw',copy,{name:'HMAC',hash:'SHA-256'},false,['sign']).finally(()=>copy.fill(0));
 const url=config.url,apikey=config.publishableKey,enc=new TextEncoder();
 return async(request:Request):Promise<Response>=>{
  const reply=(status:number,accepted:boolean)=>Response.json({accepted},{status,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
  const u=new URL(request.url);
  if(u.origin!=='https://talaworks-api.ceintelly.com'||u.pathname!==PAYMENT_WEBHOOK_PATH||u.search||request.method!=='POST'||request.headers.has('origin')||request.headers.has('content-encoding')||request.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json')return reply(400,false);
  const signature=request.headers.get('paymongo-signature'),len=request.headers.get('content-length');
  if(!signature||signature.length>256||len!==null&&(!/^[1-9][0-9]{0,5}$/.test(len)||Number(len)>262144))return reply(400,false);
  let evidence;
  const signal=AbortSignal.any([request.signal,AbortSignal.timeout(20000)]);
  try{
   const raw=await collectStorageResponse(new Response(request.body),262144,len===null?null:Number(len),signal);
   evidence=authenticate(raw,signature);
  }catch{return reply(400,false);}
  try{
   if(signal.aborted)return reply(503,false);
   if(admit){const decision=await admit(signal);if(signal.aborted||decision==='unavailable')return reply(503,false);if(decision==='limited')return reply(429,false);if(decision!=='allowed')return reply(503,false);}
   const envelope=JSON.stringify({version:4,live:true,expiresAt:Math.floor(Date.now()/1000)+60,...evidence});
   const mac=await crypto.subtle.sign('HMAC',await key,enc.encode('talaworks-payment-ingress-v4\n'+envelope));
   const p_signature=Array.from(new Uint8Array(mac),x=>x.toString(16).padStart(2,'0')).join('');
   const result=await machineJsonRequest(http,url+'/rest/v1/rpc/tw_payment_confirmed_event_v4',{method:'POST',headers:{apikey,'content-type':'application/json'},body:JSON.stringify({p_envelope:envelope,p_signature})},4096,signal);
   if(result!==evidence.invoiceId)return fail();
   return reply(200,true);
  }catch{return reply(503,false);}
 };
}
