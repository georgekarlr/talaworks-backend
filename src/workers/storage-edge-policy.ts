// Unregistered storage edge candidate. The existing direct API policy and
// production entrypoint remain unchanged. Only exact reviewed storage routes.
import {storageRoute} from './storage-routes.ts';
import {attachmentPlanningReviewed} from './attachment-planning-routes.ts';
import {normalizeStorageRequest,planStorageBody,storageAllowedHeaders,validateStorageQuery} from './storage-request.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
import {ApiError} from '../http/gateway.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import type {createHttpStorageRuntime} from '../storage/http-storage-runtime.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
type Capabilities=NonNullable<ReturnType<typeof createHttpStorageRuntime>>['capabilities'];
type Dispatch=(request:Request)=>Promise<Response>;
type Verify=(token:string)=>Promise<VerifiedActor>;
type Env=Record<string,unknown>;
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const bearer=/^Bearer [A-Za-z0-9._~-]{20,8192}$/;
function enabled(c:Capabilities,feature:string){
 const base=c.fileLifecycle===true&&c.attachmentTransfer===true&&c.attachmentDownload===true;
 const staff=base&&c.staffOutputPages===true;
 const transfer=staff&&c.staffOutputTransfers===true;
 const multipart=base&&c.attachmentMultipart===true;
 return feature==='base'?base:feature==='staffPages'?staff:feature==='staffTransfers'?transfer:feature==='releasedPages'?base&&c.releasedOutputPages===true&&c.approvalOutputDownloads===true:feature==='multipart'?multipart:feature==='staffMultipart'?multipart&&transfer&&c.staffMultipart===true:false;
}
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
async function fixedDownload(response:Response,out:Headers){
 const raw=response.headers.get('x-talaworks-verified-length');
 if(!raw||! /^[1-9][0-9]{0,7}$/.test(raw)||Number(raw)>MAX_STAGED_BYTES||!response.body||response.headers.get('content-type')!=='application/octet-stream'||response.headers.get('content-disposition')!=='attachment'||response.headers.has('content-encoding')){
  void response.body?.cancel().catch(()=>{});throw new ApiError(503,'SERVICE_UNAVAILABLE');
 }
 const n=Number(raw),declared=response.headers.get('content-length');
 if(declared!==null&&declared!==raw){void response.body.cancel().catch(()=>{});throw new ApiError(503,'SERVICE_UNAVAILABLE');}
 const reader=response.body.getReader(),bytes=new Uint8Array(n);let used=0,complete=false;
 try{
  while(true){const chunk=await reader.read();if(chunk.done){complete=true;break;}if(chunk.value.byteLength>n-used)throw new ApiError(503,'SERVICE_UNAVAILABLE');bytes.set(chunk.value,used);used+=chunk.value.byteLength;}
  if(used!==n)throw new ApiError(503,'SERVICE_UNAVAILABLE');
 }finally{if(!complete)void reader.cancel().catch(()=>{});reader.releaseLock();}
 out.set('content-length',raw);out.set('cache-control','private, no-store');
 return new Response(bytes,{status:200,headers:out});
}
export function createStorageEdgeDispatcher(frontend:string,capabilities:Capabilities,verify:Verify,dispatch:Dispatch){
 if(new URL(frontend).origin!==frontend||!frontend.startsWith('https://'))throw Error('STORAGE_EDGE_UNAVAILABLE');
 const caps=Object.freeze({...capabilities});
 let active=0;const actors=new Set<string>();
 return async(request:Request,env:Env,dispatchRequest:Dispatch=dispatch):Promise<Response>=>{
  const h=headers(request,frontend),error=(status:number,code:string)=>Response.json({error:code},{status,headers:h});
  const unavailable=()=>error(503,'SERVICE_UNAVAILABLE');
  let actorId:string|undefined;
  try{
   const u=new URL(request.url),r=storageRoute(u.pathname);
   if(u.origin!==API_ORIGIN||!r||env.TALAWORKS_WORKER_API_REVIEWED!=='true'||env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED!=='true'||env.TALAWORKS_WORKER_STORAGE_ROUTES_REVIEWED!=='true'||env.TALAWORKS_WORKER_ACCEPTANCE_REVIEWED==='true'||env.TALAWORKS_WORKER_PROBE_REVIEWED==='true'||!attachmentPlanningReviewed(env)||!enabled(caps,r.feature))return unavailable();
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
   const plan=planStorageBody(request,r),auth=request.headers.get('authorization')??'';
   if(!bearer.test(auth))return error(401,'SIGN_IN_REQUIRED');
   await limit(request,env);
   const actor=await verify(auth.slice(7));
   if(!uuid(actor?.principalId)||!uuid(actor?.sessionId))return error(403,'ACCESS_DENIED');
   // Local guard covers binary uploads, download and multipart operations.
   // Distributed/response-stream lifetime admission is still a rollout blocker.
   if(plan.kind==='binary'||plan.kind==='empty'||u.pathname.endsWith('/download')){
    if(active>=2||actors.has(actor.principalId))return error(429,'TRY_AGAIN_LATER');
    actorId=actor.principalId;active++;actors.add(actorId);
   }
   const normalized=await normalizeStorageRequest(request,plan);
   const response=await dispatchRequest(normalized);
   if(response.status>=300&&response.status<400){void response.body?.cancel().catch(()=>{});return unavailable();}
   // Dispatch is the trusted existing app, not a generic upstream proxy.
   const out=new Headers(h);
   for(const name of ['content-type','content-length','content-disposition','content-security-policy']){
    const v=response.headers.get(name);if(v!==null)out.set(name,v);
   }
   if(u.pathname.endsWith('/download')&&response.status===200)return await fixedDownload(response,out);
   return new Response(response.body,{status:response.status,headers:out});
  }catch(e){
   if(e instanceof ApiError&&[400,401,403,405,409,413,415,429,503].includes(e.status))return error(e.status,e.code);
   return unavailable();
  }finally{if(actorId){actors.delete(actorId);active--;}}
 };
}
