// Direct production API policy; no generic proxy, no secret in a URL.
import {closureProfile} from '../http/received-closure.ts';
import {deviceAction,serveDevice} from './device-session.mjs';
import type {createIdentityRuntime} from '../http/identity-runtime.ts';
import {emailAccountRoute} from './email-account-routes.ts';
import {normalizeIdentityPost} from './json-request.ts';
import {organizationMethods} from './organization-routes.ts';
import {attachmentPlanningMethods,attachmentPlanningReviewed} from './attachment-planning-routes.ts';
import {dataRoute,dataReview} from './data-routes.ts';
import {groupRoute,groupReview} from './group-routes.ts';
import {readinessFailureStages} from './native-identity-probe.ts';
export const API_ORIGIN='https://talaworks-api.ceintelly.com';
const routes=new Map([
 ['/health','GET'],['/ready','GET'],['/api/v1/health','GET'],
 ['/api/v1/auth/options','GET'],['/api/v1/auth/encryption-key','GET'],
 ['/api/v1/auth/sign-in','POST'],['/api/v1/auth/session','GET'],
 ['/api/v1/auth/sign-out','POST'],['/api/v1/capabilities','GET'],
]);
const probePath='/api/v1/_operator/worker-check';
const acceptanceRoutes=new Set(['/api/v1/auth/encryption-key','/api/v1/auth/sign-in','/api/v1/auth/session','/api/v1/auth/sign-out']);
const maxAcceptanceWindow=30*60*1000;
function acceptanceWindow(value:unknown,now=Date.now()){
 if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(value))return false;
 const expiry=Date.parse(value);return Number.isFinite(expiry)&&expiry>now&&expiry-now<=maxAcceptanceWindow;
}
const credentialRoutes=new Set(['/api/v1/auth/encryption-key','/api/v1/auth/sign-in']);
type Dispatch=(request:Request)=>Promise<Response>;
type Probe=(path:string)=>Promise<Response>;
type Bindings=Record<string,unknown>;
function headers(request:Request,frontend:string){
 const h=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});
 if(request.headers.get('origin')===frontend){h.set('access-control-allow-origin',frontend);h.set('vary','Origin');}
 return h;
}
function error(request:Request,frontend:string,status:number,code:string){
 return Response.json({error:code},{status,headers:headers(request,frontend)});
}
async function limit(request:Request,env:Bindings,kind:string):Promise<'allowed'|'limited'|'unavailable'>{
 const binding=env.TALAWORKS_AUTH_RATE_LIMITER as {limit?:(args:{key:string})=>Promise<{success:boolean}>}|undefined;
 // Only Cloudflare's edge-provided address on the dedicated direct hostname.
 // Never trust a client-supplied forwarding chain or user-selected identifier.
 const ip=request.headers.get('cf-connecting-ip');
 if(!binding||typeof binding.limit!=='function'||!ip||ip.length>45||!(/^[0-9a-fA-F:.]+$/.test(ip)))return 'unavailable';
 try{const r=await binding.limit({key:kind+':'+ip});return r?.success===true?'allowed':r?.success===false?'limited':'unavailable';}catch{return 'unavailable';}
}
async function proofMatches(actual:string|null,expected:unknown){
 const hex=/^[0-9a-f]{64}$/;
 if(typeof expected!=='string'||actual===null||!hex.test(actual)||!hex.test(expected))return false;
 const enc=new TextEncoder(),msg=enc.encode('talaworks-worker-probe-v1');
 const key=await crypto.subtle.importKey('raw',enc.encode(expected),{name:'HMAC',hash:'SHA-256'},false,['verify']);
 const candidate=await crypto.subtle.importKey('raw',enc.encode(actual),{name:'HMAC',hash:'SHA-256'},false,['sign']);
 return crypto.subtle.verify('HMAC',key,await crypto.subtle.sign('HMAC',candidate,msg),msg);
}
// An empty HTTP POST can be represented by an empty stream rather than null.
async function emptyProbeBody(request:Request):Promise<boolean>{
 const length=request.headers.get('content-length');
 if(length!==null&&length!=='0')return false;
 if(!request.body)return true;
 const reader=request.body.getReader();
 try{
  for(let i=0;i<4;i++){
   const chunk=await reader.read();
   if(chunk.done)return true;
   if(chunk.value?.byteLength)return false;
  }
  return false;
 }finally{
  try{await reader.cancel();}catch{/* No body content is logged. */}
  reader.releaseLock();
 }
}
export async function dispatchDirectApi(request:Request,env:Bindings,frontend:string,dispatch:Dispatch,probe?:Probe,identity?:ReturnType<typeof createIdentityRuntime>):Promise<Response>{
 const url=new URL(request.url),path=url.pathname;
 const unavailable=()=>error(request,frontend,503,'SERVICE_UNAVAILABLE');
 try{
  if(url.origin!==API_ORIGIN)return unavailable();
  if(url.search)return error(request,frontend,400,'INVALID_REQUEST');
  const origin=request.headers.get('origin');
  if(origin!==null&&origin!==frontend)return error(request,frontend,403,'ACCESS_DENIED');
  const publicOn=env.TALAWORKS_WORKER_PUBLIC_API_REVIEWED==='true';
  const probeOn=env.TALAWORKS_WORKER_PROBE_REVIEWED==='true';
  const acceptanceOn=env.TALAWORKS_WORKER_ACCEPTANCE_REVIEWED==='true';
  if(Number(publicOn)+Number(probeOn)+Number(acceptanceOn)>1)return unavailable();
  if(path==='/health'||path==='/api/v1/health'){
   if(request.method!=='GET')return error(request,frontend,405,'METHOD_NOT_ALLOWED');
   return dispatch(request);
  }
  if(path===probePath){
   if(!probeOn||publicOn||request.method!=='POST'||!await proofMatches(request.headers.get('x-talaworks-operator-proof'),env.TALAWORKS_API_PROBE_SECRET))return unavailable();
   // Details are available only after the independently configured proof is verified.
   const checks:Record<string,number>={};
   const result=()=>{const ready=Object.keys(checks).length===4&&Object.values(checks).every(s=>s===200);return Response.json({ready,checks},{status:ready?200:503,headers:headers(request,frontend)});};
   if(!await emptyProbeBody(request)){checks.requestBody=400;return result();}
   const allowed=await limit(request,env,'operator');
   if(allowed!=='allowed'){checks.rateLimiter=allowed==='limited'?429:503;return result();}
   for(const [name,route] of [['health','/health'],['readiness','/ready'],['options','/api/v1/auth/options'],['challenge','/api/v1/auth/encryption-key']]){
    try{
     if(!probe){checks[name]=503;break;}
     const r=await probe(route);
     checks[name]=r.status;
     if(name==='readiness'&&r.status!==200){const stage=readinessFailureStages.find(s=>s===r.headers.get('x-talaworks-internal-readiness-stage'));if(stage)checks[stage]=503;}
     if(r.body)await r.body.cancel();if(r.status!==200)break;
    }catch{checks[name]=503;break;}
   }
   return result();
  }
  if(!publicOn&&!acceptanceOn)return unavailable();
  const organization=organizationMethods(path);
  const orgOn=env.TALAWORKS_WORKER_ORGANIZATION_REVIEWED==='true';
  if(organization&&!orgOn)return unavailable();
  if(organization&&path.endsWith('/annual-checkout')&&
    (!publicOn||origin!==frontend||env.TALAWORKS_ANNUAL_CHECKOUT_REVIEWED!=='true'))return unavailable();
  const group=groupRoute(path),groups=groupReview(env);
  if(group&&!groups[group.feature])return unavailable();
  const data=dataRoute(path),features=dataReview(env);
  if(data&&!features[data.feature])return unavailable();
  const planning=attachmentPlanningMethods(path);
  if(planning&&!attachmentPlanningReviewed(env))return unavailable();
  const scoped=organization??group?.methods??data?.methods??planning;
  // CLI-only acceptance: exact identity/approved organization routes, bounded expiry,
  // proof on every request, no browser origin or CORS preflight.
  if(acceptanceOn){
   if((!acceptanceRoutes.has(path)&&!scoped)||origin!==null||request.method==='OPTIONS'||!acceptanceWindow(env.TALAWORKS_WORKER_ACCEPTANCE_UNTIL)||!await proofMatches(request.headers.get('x-talaworks-operator-proof'),env.TALAWORKS_API_PROBE_SECRET))return unavailable();
  }
  const device=deviceAction(path);
  if(publicOn&&device)return await serveDevice(request,env,frontend,identity,device,limit,normalizeIdentityPost);
  const emailAccount=emailAccountRoute(path,env);
  const identityMethod=emailAccount?'POST':routes.get(path);
  const methods=scoped??(identityMethod?[identityMethod]:undefined);
  if(!methods)return unavailable();
  if(request.method==='OPTIONS'){
   if(origin!==frontend||!methods.includes(request.headers.get('access-control-request-method')??''))return error(request,frontend,403,'ACCESS_DENIED');
   const requested=(request.headers.get('access-control-request-headers')||'').split(',').map(s=>s.trim().toLowerCase()).filter(Boolean);
   if(requested.some(s=>!['authorization','content-type','x-talaworks-contract'].includes(s)))return error(request,frontend,403,'ACCESS_DENIED');
   const h=headers(request,frontend);h.set('access-control-allow-methods',methods.join(', '));h.set('access-control-allow-headers','authorization, content-type, x-talaworks-contract');
   h.set('vary','Origin, Access-Control-Request-Method, Access-Control-Request-Headers');return new Response(null,{status:204,headers:h});
  }
  const method=request.method;
  if(!methods.includes(method))return error(request,frontend,405,'METHOD_NOT_ALLOWED');
  if(emailAccount||acceptanceOn||scoped||credentialRoutes.has(path)){
   const allowed=await limit(request,env,acceptanceOn?'acceptance':planning?'attachment-plan':data?'data':group?'group':organization?'organization':'auth');
   if(allowed!=='allowed')return allowed==='limited'?error(request,frontend,429,'RATE_LIMITED'):unavailable();
  }
  if(method==='POST'){
   const normalized=await normalizeIdentityPost(request);
   if('status' in normalized)return error(request,frontend,normalized.status,normalized.code);
   return await dispatch(normalized.request);
  }
  if(acceptanceOn||scoped){
   // Bodyless GET/DELETE requests never forward proof or arbitrary headers.
   if(request.body||request.headers.has('transfer-encoding')||request.headers.get('content-length')&&request.headers.get('content-length')!=='0')return error(request,frontend,400,'INVALID_REQUEST');
   const clean=new Headers();
   for(const name of ['authorization','x-talaworks-contract','origin']){const value=request.headers.get(name);if(value!==null)clean.set(name,value);}
   const list=data?.feature==='receivedPages'||(data?.feature==='processing'&&path.endsWith('/data-received'));
   if(list&&method==='GET'&&env.TALAWORKS_WORKER_RECEIVED_CLOSURE_REVIEWED==='true'&&
      request.headers.get('accept')===closureProfile)clean.set('accept',closureProfile);
   return await dispatch(new Request(request.url,{method,headers:clean,redirect:'manual'}));
  }
  return await dispatch(request);
 }catch{return unavailable();}
}
