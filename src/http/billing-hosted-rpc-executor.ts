// Unregistered, request-owned caller-token RPC candidate. No credentials
// acquired here, no service-role key, no arbitrary RPC path, no retries.
// The future DB function MUST derive canonical actor from verified JWT,
// recheck live session/payer/contract and commit atomically before response.
// Expected actor is never supplied as RPC authority.
import {parseHostedBillingTransactionRequest,type HostedBillingTransactionExecutor} from './billing-hosted-transaction-port.ts';
import type {BillingReviewActor} from './billing-review-service.ts';
import {storageJsonRequest} from '../storage/storage-json-response.ts';
export const BILLING_HOSTED_RPC='tw_billing_review_transaction_v1';
export const BILLING_HOSTED_RPC_REVIEWED=false as const;
const fail=():never=>{throw Error('BILLING_HOSTED_RPC_UNAVAILABLE');};
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
function pin(a:BillingReviewActor){
 if(!a||!id(a.principalId)||!id(a.sessionId))return fail();
 return Object.freeze({principalId:a.principalId,sessionId:a.sessionId});
}
const same=(a:BillingReviewActor,b:BillingReviewActor)=>a.principalId===b.principalId&&a.sessionId===b.sessionId;
type Config=Readonly<{project:string;publishableKey:string;authorization:string;actor:BillingReviewActor;signal:AbortSignal;http:typeof fetch;verify:(token:string,signal:AbortSignal)=>Promise<BillingReviewActor>;rpcReviewed?:boolean}>;
export function createBillingHostedRpcExecutor(config:Config):HostedBillingTransactionExecutor{
 const {project,publishableKey,authorization,signal,http,verify}=config,expected=pin(config.actor);
 if(!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(project)||!/^sb_publishable_[A-Za-z0-9_-]+$/.test(publishableKey)||publishableKey.length>512||!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(authorization)||authorization.length>8200||signal.aborted||typeof http!=='function'||typeof verify!=='function')return fail();
 const enabled=config.rpcReviewed===true,url=project+'/rest/v1/rpc/'+BILLING_HOSTED_RPC;
 let consumed=false;
 // A request-local executor accepts exactly one operation, even on failure.
 // No token/actor/path switching, response-derived retry or fallback.
 return Object.freeze({async invoke(raw,requestSignal){
  if(!enabled||consumed||signal.aborted||requestSignal.aborted)return fail();
  consumed=true;
  try{
   const request=parseHostedBillingTransactionRequest(raw);
   if(!same(request.actor,expected))return fail();
   const deadline=AbortSignal.any([signal,requestSignal,AbortSignal.timeout(10000)]);
   const checked=async()=>{deadline.throwIfAborted();const a=pin(await verify(authorization.slice(7),deadline));deadline.throwIfAborted();if(!same(a,expected))return fail();};
   await checked();
   const body=JSON.stringify({p_version:request.version,p_operation:request.operation});
   if(new TextEncoder().encode(body).byteLength>2048)return fail();
   const restricted:typeof fetch=async(input,init)=>{
    if(input!==url||init?.method!=='POST'||init.body!==body||deadline.aborted)return fail();
    const response=await http(url,{...init,redirect:'error',credentials:'omit',cache:'no-store'});
    if(response.status!==200||response.redirected||response.headers.has('content-encoding')){void response.body?.cancel().catch(()=>{});return fail();}
    return response;
   };
   const result=await storageJsonRequest(restricted,url,{method:'POST',headers:{apikey:publishableKey,authorization,'content-type':'application/json',accept:'application/json'},body},65536,deadline);
   await checked();
   return result;
  }catch{return fail();}
 }});
}
