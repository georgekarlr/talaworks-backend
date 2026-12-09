// Unregistered storage edge candidate. The existing direct API policy and
// production entrypoint remain unchanged. Only exact reviewed storage routes.
import {storageRoute,hostedStorageAdmission} from './storage-routes.ts';
import {workerStorageFeatures,type StorageCapabilities} from './storage-features.ts';
import {normalizeStorageRequest,planStorageBody,storageAllowedHeaders,validateStorageQuery} from './storage-request.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
import {ApiError} from '../http/gateway.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import {collectStorageResponse,MAX_STORAGE_JSON_RESPONSE} from './storage-response.ts';
import {AdmissionBusy} from './admission-lifecycle.ts';
import type {StorageEdgeAdmission} from './storage-edge-admission.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
type Capabilities=StorageCapabilities;
type Dispatch=(request:Request,actor:VerifiedActor,lease?:Readonly<AdmissionLease>)=>Promise<Response>;
type Verify=(token:string)=>Promise<VerifiedActor>;
type Env=Record<string,unknown>;
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const bearer=/^Bearer [A-Za-z0-9._~-]{20,8192}$/;
function headers(request:Request,frontend:string){
 const h=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});
 if(request.headers.get('origin')===frontend){h.set('access-control-allow-origin',frontend);h.set('vary','Origin');}
 return h;
}
async function limit(request:Request,env:Env){
 const binding=env.TALAWORKS_STORAGE_RATE_LIMITER as {limit?:(args:{key:string})=>Promise<{success:boolean}>}|undefined;
 const ip=request.headers.get('cf-connecting-ip');
 if(!binding||typeof binding.limit!=='function'||!ip||ip.length>45||! /^[0-9a-fA-F:.]+$/.test(ip))throw new ApiError(503,'SERVICE_UNAVAILABLE');
 let result;try{result=await binding.limit({key:'storage:'+ip});}catch{throw new ApiError(503,'SERVICE_UNAVAILABLE');}
 if(result?.success===false)throw new ApiError(429,'RATE_LIMITED');
 if(result?.success!==true)throw new ApiError(503,'SERVICE_UNAVAILABLE');
}
// workerd's Node bridge can drop Content-Length on a streamed response.
 // The internal app supplies its already verified length. Rebuild a bounded
 // fixed-size response; never forward the internal header to the caller.
async function fixedDownload(response:Response,out:Headers,signal:AbortSignal){
 const raw=response.headers.get('x-talaworks-verified-length');
 if(!raw||! /^[1-9][0-9]{0,7}$/.test(raw)||Number(raw)>MAX_STAGED_BYTES||!response.body||response.headers.get('content-type')!=='application/octet-stream'||response.headers.get('content-disposition')!=='attachment'||response.headers.has('content-encoding')){
  void response.body?.cancel().catch(()=>{});throw new ApiError(503,'SERVICE_UNAVAILABLE');
 }
 const n=Number(raw),declared=response.headers.get('content-length');
 if(declared!==null&&declared!==raw){void response.body.cancel().catch(()=>{});throw new ApiError(503,'SERVICE_UNAVAILABLE');}
 const bytes=await collectStorageResponse(response,n,n,signal);
 out.set('content-length',raw);out.set('cache-control','private, no-store');
 return new Response(bytes,{status:200,headers:out});
}
export function createStorageEdgeDispatcher(frontend:string,capabilities:Capabilities,verify:Verify,dispatch:Dispatch,distributed?:StorageEdgeAdmission,mode:'legacy'|'hosted'='legacy'){
 if((mode!=='legacy'&&mode!=='hosted')||mode==='hosted'&&!distributed||distributed!==undefined&&typeof distributed?.run!=='function')throw Error('STORAGE_EDGE_UNAVAILABLE');
 if(new URL(frontend).origin!==frontend||!frontend.startsWith('https://'))throw Error('STORAGE_EDGE_UNAVAILABLE');
 const caps=Object.freeze({...capabilities});
 let active=0,inFlight=0;const actors=new Set<string>();
 return async(request:Request,env:Env,dispatchRequest:Dispatch=dispatch):Promise<Response>=>{
  const h=headers(request,frontend),error=(status:number,code:string)=>Response.json({error:code},{status,headers:h});
  const unavailable=()=>error(503,'SERVICE_UNAVAILABLE');
  let actorId:string|undefined,admitted=false;
  try{
   const u=new URL(request.url),r=storageRoute(u.pathname);
   if(u.origin!==API_ORIGIN||!r||!workerStorageFeatures(env,caps)[r.feature])return unavailable();
   const origin=request.headers.get('origin');
   if(origin!==null&&origin!==frontend)return error(403,'ACCESS_DENIED');
   validateStorageQuery(u,r);
   if(request.method==='OPTIONS'){
    const method=request.headers.get('access-control-request-method')??'';
    if(origin!==frontend||!r.methods.includes(method))return error(403,'ACCESS_DENIED');
    const allowed=storageAllowedHeaders(r,method);
    const requested=(request.headers.get('access-control-request-headers')??'').split(',').map(s=>s.trim().toLowerCase()).filter(Boolean);
    if(requested.some(s=>!allowed.includes(s)))return error(403,'ACCESS_DENIED');
    h.set('access-control-allow-methods',r.methods.join(', '));h.set('access-control-allow-headers',allowed.join(', '));h.set('vary','Origin, Access-Control-Request-Method, Access-Control-Request-Headers');
    return new Response(null,{status:204,headers:h});
   }
   if(!r.methods.includes(request.method))return error(405,'METHOD_NOT_ALLOWED');
   const admissionKind=mode==='hosted'?hostedStorageAdmission(u.pathname,request.method):r.admission;
   if(!admissionKind||mode==='hosted'&&admissionKind==='local')return unavailable();
   const plan=planStorageBody(request,r),auth=request.headers.get('authorization')??'';
   if(!bearer.test(auth))return error(401,'SIGN_IN_REQUIRED');
   // Include authentication and small JSON operations in the local ceiling.
   if(inFlight>=8)return error(429,'TRY_AGAIN_LATER');
   inFlight++;admitted=true;
   await limit(request,env);
   const actor=await verify(auth.slice(7));
   if(!uuid(actor?.principalId)||!uuid(actor?.sessionId))return error(403,'ACCESS_DENIED');
   // Local guard covers binary uploads, download and multipart operations.
   // Distributed/response-stream lifetime admission is still a rollout blocker.
   if(admissionKind!=='local'){
    if(active>=2||actors.has(actor.principalId))return error(429,'TRY_AGAIN_LATER');
    actorId=actor.principalId;active++;actors.add(actorId);
   }
   const pinned=Object.freeze({principalId:actor.principalId,sessionId:actor.sessionId});
   const work=async(lease?:Readonly<AdmissionLease>,operationSignal?:AbortSignal):Promise<Response>=>{
    const normalized=await normalizeStorageRequest(request,plan,undefined,operationSignal);
    if(operationSignal?.aborted)throw Error('ADMISSION_EDGE_UNAVAILABLE');
    const response=await dispatchRequest(normalized,pinned,lease);
    if(response.status>=300&&response.status<400){void response.body?.cancel().catch(()=>{});return unavailable();}
    // Dispatch is the trusted existing app, not a generic upstream proxy.
    const out=new Headers(h);
    for(const name of ['content-type','content-length','content-disposition','content-security-policy']){
     const v=response.headers.get(name);if(v!==null)out.set(name,v);
    }
    const deadline=AbortSignal.any([request.signal,AbortSignal.timeout(30000),...(operationSignal?[operationSignal]:[])]);
    if(u.pathname.endsWith('/download')&&response.status===200)return await fixedDownload(response,out,deadline);
    // Only bounded application JSON leaves this internal bridge. Do not
    // release the local slot while an unread response body is outstanding.
    const type=response.headers.get('content-type')?.split(';')[0].trim().toLowerCase();
    if(type!=='application/json'||response.headers.has('content-encoding')){void response.body?.cancel().catch(()=>{});return unavailable();}
    const length=response.headers.get('content-length');
    if(length!==null&&(!/^(0|[1-9][0-9]{0,8})$/.test(length)||Number(length)>MAX_STORAGE_JSON_RESPONSE)){void response.body?.cancel().catch(()=>{});return unavailable();}
    const bytes=await collectStorageResponse(response,MAX_STORAGE_JSON_RESPONSE,length===null?null:Number(length),deadline);
    out.delete('content-disposition');out.delete('content-security-policy');out.set('content-length',String(bytes.length));
    return new Response(bytes,{status:response.status,headers:out});
   };
   if(distributed&&admissionKind!=='local'){
    // Hold local and distributed admission before normalization and until
    // bounded response collection AND independent settlement complete.
    return await distributed.run(admissionKind,pinned,()=>verify(auth.slice(7)),request.signal,work,Object.freeze({path:u.pathname,method:request.method}));
   }
   return await work();
  }catch(e){
   if(e instanceof AdmissionBusy)return error(429,'TRY_AGAIN_LATER');
   if(e instanceof ApiError&&[400,401,403,405,409,413,415,429,503].includes(e.status))return error(e.status,e.code);
   return unavailable();
  }finally{if(actorId){actors.delete(actorId);active--;}if(admitted)inFlight--;}
 };
}
