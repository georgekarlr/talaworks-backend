// CI only: actual Node bridge + HTTP storage runtime. No production entry
// registration, credential provisioning or external network.
import {httpServerHandler} from 'cloudflare:node';
import {env} from 'cloudflare:workers';
import {createApp} from '../../src/http/app.ts';
import {createIdentityRuntime} from '../../src/http/identity-runtime.ts';
import {composeHttpStorageApi} from '../../src/http/http-storage-api.ts';
import {createHttpStorageRuntime,type HttpStorageRuntimeConfig} from '../../src/storage/http-storage-runtime.ts';
import {createStorageEdgeDispatcher} from '../../src/workers/storage-edge-policy.ts';
import {dispatchCandidateApi} from '../../src/workers/candidate-api-dispatch.ts';
import {createStorageBridgeAdmission} from '../../src/workers/storage-bridge-admission.ts';
import {createStorageEdgeAdmission} from '../../src/workers/storage-edge-admission.ts';
import type {createAdmissionAuthority} from '../../src/workers/distributed-admission-authority.ts';
const bindings=env as Record<string,unknown>;
const cfg=JSON.parse(String(bindings.INTEGRATED_STORAGE_FIXTURE)) as HttpStorageRuntimeConfig;
const config={url:cfg.machine!.url,publishableKey:cfg.machine!.publishableKey,allowedOrigin:'https://app.example.test',groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,dataProcessingEnabled:true,attachmentPlanningEnabled:true};
const runtime=createHttpStorageRuntime(cfg)!;
const composed=composeHttpStorageApi(config,runtime);
const identity=createIdentityRuntime(composed.config);
const admission=createStorageBridgeAdmission();
const server=createApp(composed.config,fetch,composed.service,composed.multipartFactory,identity,admission.consume);
const handler=httpServerHandler(server);
const baseHandler=httpServerHandler(createApp(config,fetch,undefined,undefined,identity));
type Authority=ReturnType<typeof createAdmissionAuthority>;
type PrivateAuthority={getByName:(name:string)=>{applyCommand:Authority['apply'];settleCommand:Authority['settle']}};
const distributed=bindings.FIXTURE_PROVIDER_SETTLEMENT==='true'
 ?createStorageEdgeAdmission({
  apply:c=>(bindings.ADMISSION as PrivateAuthority).getByName('edge-admission-ci').applyCommand(c),
  settle:c=>(bindings.ADMISSION as PrivateAuthority).getByName('edge-admission-ci').settleCommand(c)
 },()=>100,bindings.FIXTURE_ERROR_PARITY==='true'?async(lease,outcome,signal,scope)=>{
  if(signal.aborted)return false;
  const binding=bindings.SETTLEMENT as {fetch:(r:Request)=>Promise<Response>};
  const r=await binding.fetch(new Request('https://settlement.fixture.invalid/classify',{method:'POST',redirect:'manual',headers:{'content-type':'application/json'},body:JSON.stringify({lease,outcome,scope})}));
  return r.status===200&&(await r.json() as {verified?:boolean}).verified===true;
 }:undefined)
 :undefined;
const edge=createStorageEdgeDispatcher(config.allowedOrigin,runtime.capabilities,token=>identity.gateway!.verifiedTransferActor(token),async()=>{throw Error('dispatch context required');},distributed);
export default {
 async fetch(request:Request,bindings:unknown,ctx:unknown):Promise<Response>{
  // Keep a single local admission guard. Supply the current invocation's
  // bridge context explicitly; never retain another request's I/O objects.
  return dispatchCandidateApi(request,bindings as Record<string,unknown>,config.allowedOrigin,runtime.capabilities,r=>baseHandler.fetch(r,bindings,ctx),r=>edge(r,bindings as Record<string,unknown>,async(normalized,actor,lease)=>{
   if(distributed&&lease){
    // Synthetic correlation ONLY. The outbound test service checks the
    // lease, actor and exact route before it observes provider activity.
    const binding=(bindings as Record<string,unknown>).SETTLEMENT as {fetch:(r:Request)=>Promise<Response>}|undefined;
    console.log('BRIDGE PROOF start entered','binding',typeof binding?.fetch==='function','aborted',normalized.signal.aborted);
    if(!binding||typeof binding.fetch!=='function'||normalized.signal.aborted)throw Error('fixture correlation unavailable');
    let r:Response;
    // Keep redirects disabled on the pinned runtime; only 204 is accepted.
    try{r=await binding.fetch(new Request('https://settlement.fixture.invalid/start',{method:'POST',redirect:'manual',headers:{'content-type':'application/json'},body:JSON.stringify({lease,path:new URL(normalized.url).pathname,method:normalized.method})}));}
    catch(e){console.log('BRIDGE PROOF start transport failed',e instanceof TypeError?'TypeError':'other');throw Error('fixture correlation unavailable');}
    console.log('BRIDGE PROOF start status',r.status);
    if(r.status!==204||normalized.signal.aborted)throw Error('fixture correlation unavailable');
   }
   const diagnostic=(bindings as Record<string,unknown>).FIXTURE_LOOPBACK_CANCEL==='true'&&!!lease;
   const observedAbort=()=>console.log('BRIDGE CANCEL normalized signal aborted');
   if(diagnostic)normalized.signal.addEventListener('abort',observedAbort,{once:true});
   const revoke=admission.issue(normalized,actor);
   try{
    const response=await handler.fetch(normalized,bindings,ctx);
    if(distributed&&lease)console.log('BRIDGE PROOF application status',response.status);
    return response;
   }finally{if(diagnostic){normalized.signal.removeEventListener('abort',observedAbort);console.log('BRIDGE CANCEL handler finally','aborted',normalized.signal.aborted);}revoke();}
  }));
 }
};
