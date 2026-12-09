// Internal hosted composition candidate. Not a serving entrypoint.
// All distributed storage work requires both an authority and an execution
// broker. Neither this adapter nor a successful response proves cessation.
import {createWorkerHostedTransferRuntime,type WorkerTransferRuntimeConfig} from './hosted-transfer-runtime.ts';
import {readWorkerMachineConfig} from './machine-bindings.ts';
import {createStorageEdgeDispatcher} from './storage-edge-policy.ts';
import {createStorageEdgeAdmission} from './storage-edge-admission.ts';
import {storageRoute} from './storage-routes.ts';
import {composeHttpStorageApi} from '../http/http-storage-api.ts';
import type {OnlineConfig} from '../http/gateway.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';

type Env=Readonly<Record<string,unknown>>;
type Authority=Parameters<typeof createStorageEdgeAdmission>[0];
type Application=ReturnType<typeof composeHttpStorageApi>;
export type HostedBridgeContext=Readonly<{bindings:unknown;ctx:unknown}>;
export type HostedTransferScope=Readonly<{
 lease:Readonly<AdmissionLease>;method:string;path:string;
}>;
// Trusted, private execution component, not a public request or service
// binding selected by a header. It MUST implement per-call durable intent,
// fenced dispatch, nonexpiring recovery barrier and independent evidence.
// The scoped transport is the only outbound path the candidate runtime gets.
// No implementation of those hosted guarantees is supplied by this interface.
export type HostedTransferBroker=Readonly<{
 run:(scope:HostedTransferScope,signal:AbortSignal,
  work:(scopedFetch:typeof fetch)=>Promise<Response>)=>Promise<Response>;
}>;
// Host-specific internal application bridge. Must preserve actor continuity
// and use the supplied scoped transport for application outbound I/O.
export type HostedTransferBridge=(request:Request,actor:Readonly<VerifiedActor>,
 application:Application,scopedFetch:typeof fetch,context:HostedBridgeContext)=>Promise<Response>;
const fail=():never=>{throw Error('HOSTED_TRANSFER_EDGE_UNAVAILABLE');};
const denyFetch:typeof fetch=async()=>fail();

export function createHostedTransferEdge(
 env:Env,base:OnlineConfig,config:WorkerTransferRuntimeConfig,
 verify:(token:string)=>Promise<VerifiedActor>,authority:Authority,
 broker:HostedTransferBroker,bridge:HostedTransferBridge,clock=Date.now
){
 if(typeof verify!=='function'||typeof broker?.run!=='function'||typeof bridge!=='function'||typeof clock!=='function')return fail();
 const machine=readWorkerMachineConfig(env,'transfer');
 if(!machine||machine.url!==base.url||machine.publishableKey!==base.publishableKey||!base.allowedOrigin)return fail();
 // Construction is configuration-only, with a deliberately unusable transport.
 // Never retain this runtime for real operations or advertise its capabilities.
 const configured=createWorkerHostedTransferRuntime(env,config,denyFetch);
 if(!configured)return null;
 const distributed=createStorageEdgeAdmission(authority,clock);
 const frontend=base.allowedOrigin;
 const edge=createStorageEdgeDispatcher(frontend,configured.capabilities,verify,
  async()=>fail(),distributed);
 async function dispatch(request:Request,actor:VerifiedActor,lease:Readonly<AdmissionLease>|undefined,context:HostedBridgeContext){
   const url=new URL(request.url),route=storageRoute(url.pathname);
   if(!route||route.admission==='local'||!route.methods.includes(request.method)||
    !lease||lease.phase!=='active'||lease.kind!==route.admission||
    lease.principalId!==actor.principalId||lease.sessionId!==actor.sessionId||
    request.signal.aborted||lease.expiresAt<=clock())return fail();
   const scope:HostedTransferScope=Object.freeze({
    lease:Object.freeze({...lease}),method:request.method,path:url.pathname
   });
   const pinned=Object.freeze({principalId:actor.principalId,sessionId:actor.sessionId});
   let open=true,entered=false,completed:Response|undefined;
   try{
    const result=await broker.run(scope,request.signal,async transport=>{
     if(!open||entered||typeof transport!=='function'||request.signal.aborted||lease.expiresAt<=clock())return fail();
     entered=true;
     let active=true;
     const scopedFetch:typeof fetch=async(input,init)=>{
      if(!active||!open||request.signal.aborted||lease.expiresAt<=clock())return fail();
      const signal=AbortSignal.any([request.signal,...(init?.signal?[init.signal]:[]),...(input instanceof Request?[input.signal]:[])]);
      if(signal.aborted)return fail();
      // No fallback to global fetch. Retain the existing provider adapter's
      // redirect policy, body limits, authorization and no-retry contract.
      const response=await transport(input,{...init,signal});
      if(!active||!open||signal.aborted||lease.expiresAt<=clock()){
       void response.body?.cancel().catch(()=>{});return fail();
      }
      return response;
     };
     try{
      const runtime=createWorkerHostedTransferRuntime(env,config,scopedFetch);
      if(!runtime)return fail();
      const application=composeHttpStorageApi(base,runtime);
      completed=await bridge(request,pinned,application,scopedFetch,context);
      if(!(completed instanceof Response)||request.signal.aborted||lease.expiresAt<=clock())return fail();
      return completed;
     }finally{active=false;}
    });
    if(!entered||!completed||result!==completed||request.signal.aborted||lease.expiresAt<=clock())return fail();
    return result;
   }catch{
    if(completed?.body)void completed.body.cancel().catch(()=>{});
    return fail();
   }finally{open=false;}
 }
 // Local-classified routes have no distributed lease in the existing edge.
 // Explicitly deny them in this partial composition, including local writes.
 // No capabilities endpoint, public registration or direct dispatch escape.
 return async(request:Request,context:HostedBridgeContext):Promise<Response>=>{
  const route=storageRoute(new URL(request.url).pathname);
  if(!context||!route||route.admission==='local'){
   return Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});
  }
  return edge(request,env as Record<string,unknown>,(normalized,actor,lease)=>dispatch(normalized,actor,lease,context));
 };
}
