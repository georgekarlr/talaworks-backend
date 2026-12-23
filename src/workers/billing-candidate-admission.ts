// Shared bounded admission for the two unmounted billing candidates.
import type {BillingReviewActor} from '../http/billing-review-service.ts';
import {normalizeStorageRequest} from './storage-request.ts';
import {withinStorageDeadline} from './workflow-ledger-request-admission.ts';
import {ApiError} from '../http/gateway.ts';
import type {BillingDistributedAdmission} from './billing-distributed-admission.ts';
import {BILLING_READ_PATH} from '../http/billing-review-read-service.ts';
import {BILLING_COMMAND_PATH} from '../http/billing-review-command-service.ts';
const bearer=/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const httpsOrigin=(v:string)=>{try{return v.startsWith('https://')&&new URL(v).origin===v;}catch{return false;}};
export type BillingCandidateAdmission=Readonly<{apiOrigin:string;frontendOrigin:string;candidateReviewed?:boolean;verify:(token:string,signal:AbortSignal)=>Promise<BillingReviewActor>;limit:(request:Request,signal:AbortSignal)=>Promise<boolean>;distributed?:BillingDistributedAdmission}>;
const actorId=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
function pinActor(v:BillingReviewActor):BillingReviewActor{
 if(!v||!actorId(v.principalId)||!actorId(v.sessionId))throw Error('BILLING_REVIEW_UNAVAILABLE');
 return Object.freeze({principalId:v.principalId,sessionId:v.sessionId});
}
// Local work bound, not a distributed quota or a transaction lock. Retain
// capacity until admitted work actually settles even if its HTTP deadline ends.
export function createBillingAdmissionBudget(){
 let active=0;
 return Object.freeze({acquire(){
  if(active>=8)return null;
  active++;let released=false;
  return ()=>{if(!released){released=true;active--;}};
 }});
}
export function createBillingCandidateAdmission(config:BillingCandidateAdmission,path:string,parse:(raw:unknown)=>unknown,run:(raw:unknown,verify:()=>Promise<BillingReviewActor>,signal:AbortSignal)=>Promise<unknown>,budget=createBillingAdmissionBudget()){
 const {apiOrigin,frontendOrigin,verify,limit}=config;
 const reviewed=config.candidateReviewed===true,distributed=config.distributed;
 const lane=path===BILLING_READ_PATH?'read':path===BILLING_COMMAND_PATH?'command':null;
 if(distributed&&(!lane||typeof distributed.admit!=='function'))throw Error('BILLING_REVIEW_UNAVAILABLE');
 if(!httpsOrigin(apiOrigin)||!httpsOrigin(frontendOrigin)||typeof verify!=='function'||typeof limit!=='function'||typeof parse!=='function'||typeof run!=='function')throw Error('BILLING_REVIEW_UNAVAILABLE');
 return async(request:Request):Promise<Response>=>{
  const headers=new Headers({'cache-control':'private, no-store','x-content-type-options':'nosniff','content-security-policy':"default-src 'none'"});
  const error=(status:number,code:string)=>Response.json({error:code},{status,headers});
  let release:(()=>void)|null=null;
  const active:{work?:Promise<unknown>}={};
  try{
   const u=new URL(request.url),origin=request.headers.get('origin');
   if(origin===frontendOrigin){headers.set('access-control-allow-origin',frontendOrigin);headers.set('vary','Origin');}
   if(!reviewed||u.origin!==apiOrigin||u.pathname!==path||u.search||u.hash||u.username||u.password)return error(503,'SERVICE_UNAVAILABLE');
   if(origin!==null&&origin!==frontendOrigin)return error(403,'ACCESS_DENIED');
   if(request.method==='OPTIONS'){
    const requested=(request.headers.get('access-control-request-headers')??'').toLowerCase().split(',').map(x=>x.trim()).filter(Boolean);
    if(origin!==frontendOrigin||request.headers.get('access-control-request-method')!=='POST'||requested.some(x=>!['authorization','content-type'].includes(x)))return error(403,'ACCESS_DENIED');
    headers.set('access-control-allow-methods','POST');headers.set('access-control-allow-headers','authorization, content-type');headers.set('vary','Origin, Access-Control-Request-Method, Access-Control-Request-Headers');
    return new Response(null,{status:204,headers});
   }
   if(request.method!=='POST')return error(405,'METHOD_NOT_ALLOWED');
   const auth=request.headers.get('authorization');
   if(!auth||auth.length>8200||!bearer.test(auth))return error(401,'SIGN_IN_REQUIRED');
   const h=request.headers,length=h.get('content-length');
   if(h.has('expect')||h.has('content-encoding')||h.has('transfer-encoding')||!request.body||length!==null&&!/^[1-9][0-9]{0,9}$/.test(length))return error(400,'INVALID_REQUEST');
   if(h.get('content-type')!=='application/json')return error(415,'JSON_REQUIRED');
   if(length!==null&&Number(length)>1024)return error(413,'REQUEST_TOO_LARGE');
   release=budget.acquire();if(!release)return error(429,'TRY_AGAIN_LATER');
   const signal=AbortSignal.any([request.signal,AbortSignal.timeout(10000)]);
   // Track the actual dependency promise, not only its deadline race.
   const tracked=<T>(fn:()=>Promise<T>)=>withinStorageDeadline(signal,()=>{
    const pending=Promise.resolve().then(fn);active.work=pending;return pending;
   });
   if(await tracked(()=>limit(request,signal))!==true)return error(429,'RATE_LIMITED');
   // Verify and freeze identity before consuming the body; reject mutable
   // verifier objects and recheck the canonical actor at the service boundary.
   const pinned=pinActor(await tracked(()=>verify(auth.slice(7),signal)));
   if(distributed&&await tracked(()=>distributed.admit(pinned,lane!,signal))!==true)return error(429,'RATE_LIMITED');
   const checked=async()=>{const now=pinActor(await withinStorageDeadline(signal,()=>verify(auth.slice(7),signal)));if(now.principalId!==pinned.principalId||now.sessionId!==pinned.sessionId)throw Error('BILLING_READ_UNAVAILABLE');return now;};
   const normalized=await normalizeStorageRequest(request,{kind:'json',length:length===null?null:Number(length),max:length===null?1024:Number(length),headers:new Headers({'content-type':'application/json'})},signal);
   let raw:unknown;try{raw=await normalized.json();parse(raw);}catch{return error(400,'INVALID_REQUEST');}
   const result=await tracked(()=>run(raw,checked,signal));
   await tracked(async()=>{await checked();});
   signal.throwIfAborted();
   const body=JSON.stringify(result);
   if(new TextEncoder().encode(body).byteLength>65536)return error(503,'SERVICE_UNAVAILABLE');
   headers.set('content-type','application/json');return new Response(body,{status:200,headers});
  }catch(e){if(e instanceof ApiError&&[400,413,415].includes(e.status))return error(e.status,e.code);return error(503,'SERVICE_UNAVAILABLE');}
  finally{if(release){const done=release;if(active.work)void active.work.then(done,done);else done();}}
 };
}
