// Private, unregistered native Worker application bridge.
// One application and one admission ticket per broker execution. No public
// handler, global transport, credentials service or cross-request I/O state.
import {httpServerHandler} from 'cloudflare:node';
import {createApp} from '../http/app.ts';
import {createIdentityRuntime} from '../http/identity-runtime.ts';
import {createStorageBridgeAdmission,STORAGE_ADMISSION_HEADER} from './storage-bridge-admission.ts';
import {storageRoute,hostedStorageAdmission} from './storage-routes.ts';
import {planStorageBody,validateStorageQuery,storageAllowedHeaders} from './storage-request.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
import {collectStorageResponse,MAX_STORAGE_JSON_RESPONSE} from './storage-response.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import type {HostedTransferBridge} from './hosted-transfer-edge.ts';

const fail=():never=>{throw Error('HOSTED_APPLICATION_BRIDGE_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const bearer=/^Bearer [A-Za-z0-9._~-]{20,8192}$/;
const cancel=(response:Response|undefined)=>{if(response?.body)void response.body.cancel().catch(()=>{});};

// Drain the native bridge response while the broker callback is still open.
// The existing outer edge will enforce its own response projection again.
async function collect(response:Response,path:string,signal:AbortSignal){
 const h=response.headers,raw=h.get('content-length');
 if(signal.aborted||response.status<200||response.status>=600||
    response.status>=300&&response.status<400||h.has('content-encoding'))return fail();
 const binary=path.endsWith('/download')&&response.status===200;
 let exact:number|null=null,max=MAX_STORAGE_JSON_RESPONSE;
 const headers=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});
 if(binary){
  const verified=h.get('x-talaworks-verified-length');
  if(!verified||! /^[1-9][0-9]{0,7}$/.test(verified)||Number(verified)>MAX_STAGED_BYTES||
     raw!==null&&raw!==verified||!response.body||
     h.get('content-type')!=='application/octet-stream'||h.get('content-disposition')!=='attachment')return fail();
  max=exact=Number(verified);
  headers.set('content-type','application/octet-stream');
  headers.set('content-disposition','attachment');
  headers.set('content-security-policy',"default-src 'none'; sandbox");
  headers.set('x-talaworks-verified-length',verified);
 }else{
  if(h.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json')return fail();
  if(raw!==null){
   if(! /^(0|[1-9][0-9]{0,8})$/.test(raw)||Number(raw)>max)return fail();
   exact=Number(raw);
  }
  headers.set('content-type','application/json; charset=utf-8');
 }
 const bytes=await collectStorageResponse(response,max,exact,signal);
 if(signal.aborted)return fail();
 headers.set('content-length',String(bytes.length));
 return new Response(bytes,{status:response.status,headers});
}

// The caller must be the hosted transfer edge, with an already normalized
// request and a broker-scoped fetch. A new ticket cannot authorize another
// method, path, token or session. Never mount this function as a fetch handler.
export const hostedApplicationBridge:HostedTransferBridge=async(request,actor,application,scopedFetch,context)=>{
 let response:Response|undefined,revoke:(()=>void)|undefined;
 try{
  const url=new URL(request.url),route=storageRoute(url.pathname);
  if(url.origin!==API_ORIGIN||url.username||url.password||url.hash||
     !route||!hostedStorageAdmission(url.pathname,request.method)||
     !uuid(actor?.principalId)||!uuid(actor?.sessionId)||request.signal.aborted||request.bodyUsed||
     !bearer.test(request.headers.get('authorization')??'')||
     request.headers.has(STORAGE_ADMISSION_HEADER)||typeof scopedFetch!=='function'||!context)return fail();
  const origin=request.headers.get('origin');
  if(origin!==null&&origin!==application.config.allowedOrigin)return fail();
  validateStorageQuery(url,route);
  const plan=planStorageBody(request,route);
  // The outer edge already normalized the bytes. Validate fixed framing
  // without reading/copying the request body again.
  if(plan.length===null||request.headers.has('transfer-encoding')||
     request.method==='POST'&&request.headers.get('content-length')!==String(plan.length))return fail();
  const allowed=new Set([...storageAllowedHeaders(route,request.method),'origin','content-length']);
  for(const key of request.headers.keys())if(!allowed.has(key))return fail();

  // Exclude sign-in credentials from the private storage-only application.
  // The user's existing token is still independently checked through the
  // canonical gateway, which uses exactly the broker-provided transport.
  const config={...application.config,credentialConfig:undefined,
   registrationEnabled:false,recoveryEnabled:false,renewalEnabled:false};
  const identity=createIdentityRuntime(config,scopedFetch);
  if(!identity.gateway)return fail();
  const admission=createStorageBridgeAdmission();
  const pinned=Object.freeze({principalId:actor.principalId,sessionId:actor.sessionId});
  const server=createApp(config,scopedFetch,application.service,application.multipartFactory,identity,admission.consume);
  const handler=httpServerHandler(server);
  revoke=admission.issue(request,pinned);
  response=await handler.fetch(request,context.bindings,context.ctx);
  // A response alone is not a settlement receipt. Finish bounded body
  // collection before returning control to the broker.
  return await collect(response,url.pathname,AbortSignal.any([request.signal,AbortSignal.timeout(30000)]));
 }catch{cancel(response);return fail();}
 finally{revoke?.();}
};
