// Isolated canonical v2 serving candidate; no default export, binding or
// production registration. Deployment-wide admission and cutover are hard
// prerequisites, not inferred from review flags or a successful response.
import {createCanonicalStorageRuntime,type CanonicalStorageRuntimeConfig} from '../storage/canonical-storage-runtime.ts';
import {createStorageEdgeDispatcher} from './storage-edge-policy.ts';
import {createCanonicalRequestAdmission,type CanonicalRequestAdmissionBinding} from './canonical-request-admission.ts';
import {hostedApplicationBridge} from './hosted-application-bridge.ts';
import {composeHttpStorageApi} from '../http/http-storage-api.ts';
import {readWorkerMachineConfig} from './machine-bindings.ts';
import {hostedStorageAdmission,storageRoute} from './storage-routes.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
import type {OnlineConfig} from '../http/gateway.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import {denyUnactivatedStorage} from './production-storage-boundary.ts';
import {dispatchCandidateApi} from './candidate-api-dispatch.ts';
const fail=():never=>{throw Error('CANONICAL_SERVING_UNAVAILABLE');};
type Config=Readonly<{
 env:Readonly<Record<string,unknown>>;base:OnlineConfig;storage:Omit<CanonicalStorageRuntimeConfig,'machine'>;
 verifyActor:(token:string)=>Promise<VerifiedActor>;
 // Trusted host must provide durable bounded request admission, including
 // reads, response collection and uncertainty. Do not synthesize a lease.
 admission:CanonicalRequestAdmissionBinding;
 identityHttp:typeof fetch;machineHttp:typeof fetch;providerHttp:typeof fetch;
}>;
export function createCanonicalServingCandidate(config:Config){
 const env=Object.freeze({...config.env}),base=Object.freeze({...config.base}),machine=readWorkerMachineConfig(env,'transfer');
 if(!machine||machine.url!==base.url||machine.publishableKey!==base.publishableKey||!base.allowedOrigin||
 !base.groupDirectoryEnabled||!base.groupIntakeSettingsEnabled||!base.dataIntakeEnabled||!base.dataProcessingEnabled||!base.attachmentPlanningEnabled||
 config.storage.review.enabled!==true||typeof config.verifyActor!=='function'||typeof config.admission?.fetch!=='function'||
 typeof config.identityHttp!=='function'||typeof config.machineHttp!=='function'||typeof config.providerHttp!=='function')return fail();
 const unavailableHttp:typeof fetch=async()=>fail();
 const runtimeConfig={...config.storage,machine};
 // Capability discovery uses a non-executing composition only. No raw
 // machine or provider transport is retained by any reusable runtime.
 const runtime=createCanonicalStorageRuntime(runtimeConfig,unavailableHttp,unavailableHttp);
 if(!runtime)return fail();
 const admission=createCanonicalRequestAdmission(config.admission,machine.url);
 const verify=config.verifyActor,identityHttp=config.identityHttp,frontend=base.allowedOrigin;
 const unavailable=()=>Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
 const edge=createStorageEdgeDispatcher(frontend,runtime.capabilities,verify,async()=>unavailable(),admission.edge,'hosted');
 // User identity and existing domain page/removal RPCs only. Machine
 // credentials and B2 credentials cannot enter the application bridge.
 const ordinary=new Set(['tw_c2_session','tw_d2_my_attachment_page','tw_d2_my_attachment_status','tw_d2_submitted_attachment_page','tw_d2_request_attachment_removal']);
 async function fetchStorage(request:Request,bindings:unknown,ctx:unknown){
  const path=new URL(request.url).pathname;
  if(!storageRoute(path))return unavailable();
  return edge(request,env,(async(normalized,actor,lease)=>{
   const u=new URL(normalized.url),kind=hostedStorageAdmission(u.pathname,normalized.method);
   if(!lease||lease.phase!=='active'||lease.kind!==kind||lease.principalId!==actor.principalId||lease.sessionId!==actor.sessionId||
    lease.expiresAt<=Date.now()||normalized.signal.aborted)return unavailable();
   const scopedMachine=admission.transport(lease,'machine',config.machineHttp);
   const scopedProvider=admission.transport(lease,'provider',config.providerHttp);
   const scopedIdentity=admission.transport(lease,'identity',identityHttp);
   const perRequest=createCanonicalStorageRuntime(runtimeConfig,scopedMachine,scopedProvider);
   if(!perRequest)return unavailable();
   const application=composeHttpStorageApi(base,perRequest);
   let open=true;
   const scoped:typeof fetch=async(input,init)=>{
    if(!open||normalized.signal.aborted||Date.now()>=lease.expiresAt||typeof input!=='string')return fail();
    const target=new URL(input),method=init?.method??'GET';
    if(target.origin!==machine.url||target.username||target.password||target.hash||target.search||
     !(method==='GET'&&target.pathname==='/auth/v1/user'||method==='POST'&&target.pathname.startsWith('/rest/v1/rpc/')&&ordinary.has(target.pathname.slice('/rest/v1/rpc/'.length))))return fail();
    const signal=AbortSignal.any([normalized.signal,AbortSignal.timeout(Math.max(1,lease.expiresAt-Date.now())),...(init?.signal?[init.signal]:[])]);
    const response=await scopedIdentity(input,{...init,signal,redirect:'manual',cache:'no-store'});
    if(!open||signal.aborted||response.status>=300&&response.status<400){void response.body?.cancel().catch(()=>{});return fail();}
    return response;
   };
   try{return await hostedApplicationBridge(normalized,actor,application,scoped,{bindings,ctx});}
   finally{open=false;}
  }));
 }
 // This selector exists only on the unregistered candidate. Existing serving
 // entrypoint still publishes storage=false. No generic fallback for malformed
 // storage families, and no public private-recovery route.
 return Object.freeze({
  fetchStorage,
  async dispatch(request:Request,bindings:unknown,ctx:unknown,baseDispatch:(r:Request)=>Promise<Response>){
   const u=new URL(request.url);
   if(u.origin!==API_ORIGIN)return unavailable();
   if(!storageRoute(u.pathname)){
    const denied=denyUnactivatedStorage(request,frontend);if(denied)return denied;
   }
   return dispatchCandidateApi(request,env,frontend,runtime.capabilities,baseDispatch,r=>fetchStorage(r,bindings,ctx));
  }
 });
}
