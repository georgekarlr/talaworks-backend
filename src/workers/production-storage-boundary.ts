// Serving boundary for the existing API-only Worker. There is deliberately
// NO activation flag, injected storage dispatcher, private job HTTP route,
// or fallback to the unregistered hosted runtime. An independently reviewed
// integration must replace this boundary when every prerequisite is met.
import {storageRoute} from './storage-routes.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
import {assertStorageFreeCapabilities} from './worker-capability-contract.ts';
import {collectStorageResponse} from './storage-response.ts';
// Reserve storage families even for malformed IDs, unsupported methods,
// legacy unbounded routes and future subpaths. Leave attachment planning,
// ordinary submission history/intake/commands and identity routes alone.
// A denial predicate is intentionally broader than a serving allowlist.
const reserved=[
 /^\/api\/v1\/file-intake(?:\/|$)/,
 /^\/api\/v1\/organizations\/[^/]+\/group-directory\/[^/]+\/file-intake-control(?:\/|$)/,
 /^\/api\/v1\/data-submissions\/[^/]+\/(?:file-commands|draft-attachment-pages|submitted-attachment-pages|submitted-attachments|attachments|attachment-reservations|staff-output-pages|staff-output-commands|output-drafts|approval-output-pages|approval-outputs|output-acknowledgment|output-management)(?:\/|$)/
];
function headers(request:Request,frontend:string){
 const h=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});
 if(request.headers.get('origin')===frontend){h.set('access-control-allow-origin',frontend);h.set('vary','Origin');}
 return h;
}
function reject(request:Request,frontend:string,status=503,error='SERVICE_UNAVAILABLE'){
 return Response.json({error},{status,headers:headers(request,frontend)});
}
export function denyUnactivatedStorage(request:Request,frontend:string):Response|undefined{
 const u=new URL(request.url),p=u.pathname;
 if(!storageRoute(p)&&!reserved.some(r=>r.test(p)))return;
 // Preserve the direct API's origin and query rejection semantics. Never
 // advertise storage preflight or disclose private activation prerequisites.
 if(u.origin!==API_ORIGIN)return reject(request,frontend);
 if(u.search)return reject(request,frontend,400,'INVALID_REQUEST');
 const origin=request.headers.get('origin');
 if(origin!==null&&origin!==frontend)return reject(request,frontend,403,'ACCESS_DENIED');
 return reject(request,frontend);
}
export async function guardStorageFreeCapabilityResponse(request:Request,frontend:string,response:Response):Promise<Response>{
 if(new URL(request.url).pathname!=='/api/v1/capabilities'||request.method!=='GET'||response.status!==200)return response;
 try{
  if(response.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json'||response.headers.has('content-encoding')||!response.body)return reject(request,frontend);
  const length=response.headers.get('content-length');
  if(length!==null&&(!/^(0|[1-9][0-9]{0,4})$/.test(length)||Number(length)>8192))return reject(request,frontend);
  const body=await collectStorageResponse(response,8192,length===null?null:Number(length),AbortSignal.any([request.signal,AbortSignal.timeout(10000)]));
  const raw=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(body));
  assertStorageFreeCapabilities(raw);
  // Do not broaden any ordinary capability; preserve the base application
  // response body and allowed CORS semantics. Drop non-contract metadata.
  return new Response(body,{status:200,headers:{...Object.fromEntries(headers(request,frontend)), 'content-type':'application/json; charset=utf-8'}});
 }catch{return reject(request,frontend);}
 finally{if(response.body&&!response.body.locked)void response.body.cancel().catch(()=>{});}
}
