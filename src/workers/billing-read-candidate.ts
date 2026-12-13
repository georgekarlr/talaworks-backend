// Explicitly unmounted read-only HTTP candidate. No production registration.
import {BILLING_READ_PATH,createBillingReadService,parseBillingReadRequest,type BillingReadPort} from '../http/billing-review-read-service.ts';
import type {BillingReviewActor} from '../http/billing-review-service.ts';
import {normalizeStorageRequest} from './storage-request.ts';
import {withinStorageDeadline} from './ledger-request-admission.ts';
import {ApiError} from '../http/gateway.ts';
const bearer=/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const httpsOrigin=(v:string)=>{try{return v.startsWith('https://')&&new URL(v).origin===v;}catch{return false;}};
export function createBillingReadCandidate(config:Readonly<{apiOrigin:string;frontendOrigin:string;candidateReviewed?:boolean;port:BillingReadPort;verify:(token:string,signal:AbortSignal)=>Promise<BillingReviewActor>;limit:(request:Request,signal:AbortSignal)=>Promise<boolean>}>){
 const {apiOrigin,frontendOrigin,port,verify,limit}=config;
 const reviewed=config.candidateReviewed===true;
 if(!httpsOrigin(apiOrigin)||!httpsOrigin(frontendOrigin)||typeof verify!=='function'||typeof limit!=='function'||typeof port?.read!=='function')throw Error('BILLING_READ_UNAVAILABLE');
 const service=createBillingReadService(port);
 let active=0;
 return async(request:Request):Promise<Response>=>{
  const headers=new Headers({'cache-control':'private, no-store','x-content-type-options':'nosniff','content-security-policy':"default-src 'none'"});
  const error=(status:number,code:string)=>Response.json({error:code},{status,headers});
  let entered=false;
  try{
   const u=new URL(request.url),origin=request.headers.get('origin');
   if(origin===frontendOrigin){headers.set('access-control-allow-origin',frontendOrigin);headers.set('vary','Origin');}
   if(!reviewed||u.origin!==apiOrigin||u.pathname!==BILLING_READ_PATH||u.search||u.hash||u.username||u.password)return error(503,'SERVICE_UNAVAILABLE');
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
   if(active>=8)return error(429,'TRY_AGAIN_LATER');active++;entered=true;
   const signal=AbortSignal.any([request.signal,AbortSignal.timeout(10000)]);
   if(await withinStorageDeadline(signal,()=>limit(request,signal))!==true)return error(429,'RATE_LIMITED');
   // Verify before consuming the body, then again at the read boundary and release.
   const pinned=await withinStorageDeadline(signal,()=>verify(auth.slice(7),signal));
   const checked=async()=>{const now=await withinStorageDeadline(signal,()=>verify(auth.slice(7),signal));if(!pinned||now?.principalId!==pinned.principalId||now?.sessionId!==pinned.sessionId)throw Error('BILLING_READ_UNAVAILABLE');return now;};
   const normalized=await normalizeStorageRequest(request,{kind:'json',length:length===null?null:Number(length),max:length===null?1024:Number(length),headers:new Headers({'content-type':'application/json'})},signal);
   let raw:unknown;try{raw=await normalized.json();parseBillingReadRequest(raw);}catch{return error(400,'INVALID_REQUEST');}
   const result=await withinStorageDeadline(signal,()=>service.read(raw,checked,signal));
   signal.throwIfAborted();
   const body=JSON.stringify(result);
   if(new TextEncoder().encode(body).byteLength>65536)return error(503,'SERVICE_UNAVAILABLE');
   headers.set('content-type','application/json');return new Response(body,{status:200,headers});
  }catch(e){if(e instanceof ApiError&&[400,413,415].includes(e.status))return error(e.status,e.code);return error(503,'SERVICE_UNAVAILABLE');}
  finally{if(entered)active--;}
 };
}
