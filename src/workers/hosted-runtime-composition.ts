// Private source-only composition. No default export, public registration,
// scheduler, production binding or implicit provider/identity transport.
// All backing ports are trusted host-owned, not selected from request data.
import {createHash} from 'node:crypto';
import {createHostedAnchoredPersistence,type HostedOwnedPorts} from './hosted-anchored-persistence.ts';
import {createPreparedCheckpointJournal} from './prepared-admission-journal.ts';
import {preparedAdmissionPersistence} from './prepared-admission-persistence.ts';
import {createAdmissionAuthority} from './distributed-admission-authority.ts';
import {createHostedRecoveryVerifiers} from './hosted-recovery-verifiers.ts';
import type {createHostedRecoveryEvidenceVerifier,RecoveryEvidenceSource} from './hosted-recovery-evidence.ts';
import {createHostedScopeLifecycle} from './hosted-scope-lifecycle.ts';
import {createHostedFencedTransport} from './hosted-fenced-transport.ts';
import {createHostedExecutionBroker,createHostedCleanupExecutionBroker,type HostedDispatchCall,type HostedOutboundRequest} from './hosted-execution-broker.ts';
import {createHostedTransferWorker} from './hosted-transfer-worker.ts';
import {createHostedCleanupWorker} from './hosted-cleanup-worker.ts';
import {createPrivateCleanupJobs,type CleanupApproval} from './private-cleanup-jobs.ts';
import {createPrivateCleanupAuthorization,createCleanupDispatchAuthorization,type createPrivateOperatorVerifier} from './private-operator-authorization.ts';
import {readWorkerMachineConfig} from './machine-bindings.ts';
import {buildDestinationManifest,destinationFingerprint,parseScopedByosKeyConfig,type RuntimeDestination} from '../storage/destination-manifest.ts';
import type {WorkerTransferRuntimeConfig} from './hosted-transfer-runtime.ts';
import type {WorkerCleanupRuntimeConfig} from './hosted-cleanup-runtime.ts';
import type {WitnessIdentity} from './monotonic-recovery-witness.ts';
import type {AdmissionPolicy,AdmissionLease} from './distributed-storage-admission.ts';
import type {OnlineConfig} from '../http/gateway.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
import {hostedStorageAdmission,storageRoute} from './storage-routes.ts';
import {API_ORIGIN} from './direct-api-policy.ts';
type Env=Readonly<Record<string,unknown>>;
type Stores=Parameters<typeof createHostedAnchoredPersistence>[1];
type Authorize=Parameters<typeof createHostedAnchoredPersistence>[2];
type EvidenceVerifier=Awaited<ReturnType<typeof createHostedRecoveryEvidenceVerifier>>;
type OperatorVerifier=Awaited<ReturnType<typeof createPrivateOperatorVerifier>>;
type SessionCheck=(actor:Readonly<VerifiedActor>,jobId:string)=>Promise<true>;
type Common=Readonly<{
 identity:WitnessIdentity;policy:AdmissionPolicy;stores:Stores;
 intentKey:Uint8Array;manifestDigest:string;http:typeof fetch;
 evidence:RecoveryEvidenceSource;verifyEvidence:EvidenceVerifier;clock?:()=>number;
 // Host must verify actual deployment exclusivity, rollback-independent
 // owner/anchor, private invocation provenance, reviewed credentials and
 // external evidence availability. A boolean feature flag is not proof.
 assertPrivateBoundary:()=>Promise<true>;
}>;
type TransferConfig=Readonly<{
 common:Common;env:Env;base:OnlineConfig;storage:WorkerTransferRuntimeConfig;
 // Dedicated read-only identity verification; no general RPC access.
 verifyActor:(token:string)=>Promise<VerifiedActor>;
 // Must independently validate exact scoped request/target/credentials and
 // user authorization; no network mutation, no raw persistence writes.
 authorizeDispatch:(call:HostedDispatchCall,request:HostedOutboundRequest,actor:Readonly<VerifiedActor>,route:Readonly<{method:string;path:string;query:string}>,signal:AbortSignal)=>Promise<true>;
}>;
type CleanupConfig=Readonly<{
 common:Common;env:Env;storage:WorkerCleanupRuntimeConfig;
 verifyOperator:OperatorVerifier;liveSession:SessionCheck;
 verifyCanonicalTarget:(approval:CleanupApproval,call:HostedDispatchCall,request:HostedOutboundRequest,signal:AbortSignal)=>Promise<true>;
}>;
const fail=():never=>{throw Error('HOSTED_RUNTIME_UNAVAILABLE');};
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const sameActor=(a:VerifiedActor,b:VerifiedActor)=>a.principalId===b.principalId&&a.sessionId===b.sessionId;
function actor(a:VerifiedActor){
 if(!uuid(a?.principalId)||!uuid(a?.sessionId))return fail();
 return Object.freeze({principalId:a.principalId,sessionId:a.sessionId});
}
// Canonical nonsecret manifest. Host must pin reviewed expected digest.
// Purpose keys and machine credentials remain separate.
export function hostedRuntimeManifestDigest(entries:readonly RuntimeDestination[]){
 if(!Array.isArray(entries)||entries.length<1||entries.length>32||new Set(entries.map(e=>e.destinationId)).size!==entries.length)return fail();
 const sorted=entries.map(e=>{
  if(!uuid(e.destinationId)||!hash(e.fingerprint)||!['byos','talaworks_managed'].includes(e.mode))return fail();
  return [e.destinationId,e.mode,e.fingerprint];
 }).sort((a,b)=>a[0].localeCompare(b[0]));
 return createHash('sha256').update(JSON.stringify(['tw-hosted-runtime-manifest-v1',sorted])).digest('hex');
}
function common(input:Common,manifestDigest:string){
 if(!input||!uuid(input.identity?.authorityId)||!Number.isSafeInteger(input.identity.epoch)||input.identity.epoch<1||
 !hash(input.manifestDigest)||input.manifestDigest!==manifestDigest||!(input.intentKey instanceof Uint8Array)||input.intentKey.byteLength!==32||
 typeof input.http!=='function'||typeof input.evidence!=='function'||typeof input.verifyEvidence!=='function'||
 typeof input.assertPrivateBoundary!=='function'||input.clock!==undefined&&typeof input.clock!=='function')return fail();
 return Object.freeze({...input,identity:Object.freeze({...input.identity}),policy:Object.freeze({...input.policy}),stores:Object.freeze({...input.stores}),
  intentKey:new Uint8Array(input.intentKey),clock:input.clock??Date.now});
}
type PinnedCommon=ReturnType<typeof common>;
function compose(c:PinnedCommon,owned:HostedOwnedPorts,purpose:'transfer'|'cleanup',project:string){
 const id=c.identity,clock=c.clock;
 const evidence=createHostedRecoveryVerifiers(id,owned,c.evidence,c.verifyEvidence,clock);
 const journal=createPreparedCheckpointJournal(id.authorityId,owned.stores.journal,async()=>fail()).journal;
 const raw=createAdmissionAuthority({authorityId:id.authorityId,policy:c.policy},
  preparedAdmissionPersistence(id.authorityId,owned.stores.admission,journal),clock,evidence.settlement);
 const lifecycle=createHostedScopeLifecycle(id,owned,evidence.certify,clock);
 let attempted=false,settled=false,provisioned=false,lease:Readonly<AdmissionLease>|undefined,uncertain=false;
 // Record the outcome separately from the HTTP response. The edge catches
 // failures and converts them to 503; never infer release from that status.
 const authority:typeof raw=Object.freeze({
  ...raw,
  async apply(command){
   if(command.type==='acquire'){
    if(attempted)return fail();attempted=true;
    const result=await raw.apply(command);
    if(result.code==='granted'&&result.lease)lease=result.lease;
    else if(result.code!=='denied')uncertain=true;
    return result;
   }
   if(!lease||command.leaseId!==lease.leaseId||command.fence!==lease.fence||settled)return fail();
   if(command.type==='uncertain')uncertain=true;
   const result=await raw.apply(command);
   // Even an acknowledged unused release is kept conservative in this
   // composition. It cannot substitute for scope retirement.
   return result;
  },
  async settle(command){
   if(!lease||uncertain||settled||!provisioned||command.type!=='settled'||command.leaseId!==lease.leaseId||command.fence!==lease.fence)return fail();
   const result=await raw.settle(command);
   if(result.code!=='released')return fail();
   settled=true;return result;
  }
 });
 const transport=createHostedFencedTransport({purpose,project,authorityId:id.authorityId,epoch:id.epoch,manifestDigest:c.manifestDigest,
  intentKey:c.intentKey,gateFor:lifecycle.gateFor,coordinator:owned.coordinator,http:c.http,clock});
 const brokerConfig={identity:id,manifestDigest:c.manifestDigest,intentKey:c.intentKey,authority,witness:owned.witness,
  ledgerFor:async(scope:Parameters<typeof lifecycle.provision>[0])=>{
   if(provisioned||!lease||scope.leaseId!==lease.leaseId||scope.fence!==lease.fence||uncertain)return fail();
   const ledger=await lifecycle.provision(scope);provisioned=true;return ledger;
  },transport,clock};
 return Object.freeze({authority,brokerConfig,async finish(){
  if(uncertain||lease&&!settled||provisioned&&!settled)return fail();
  if(settled){if(!provisioned)return fail();await lifecycle.retire();}
 }});
}
function unavailable(request:Request,frontend:string){
 const h=new Headers({'cache-control':'no-store','x-content-type-options':'nosniff'});
 if(request.headers.get('origin')===frontend){h.set('access-control-allow-origin',frontend);h.set('vary','Origin');}
 return Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers:h});
}
export function createComposedHostedTransfer(config:TransferConfig){
 const env=Object.freeze({...config.env}),base=Object.freeze({...config.base});
 const machine=readWorkerMachineConfig(env,'transfer');
 if(!machine||machine.url!==base.url||machine.publishableKey!==base.publishableKey||!base.allowedOrigin||
 typeof config.verifyActor!=='function'||typeof config.authorizeDispatch!=='function'||config.storage.review.enabled!==true)return fail();
 const managed=Object.freeze((config.storage.managed??[]).map(x=>Object.freeze(parseScopedByosKeyConfig(x))));
 const byos=Object.freeze((config.storage.byos??[]).map(x=>Object.freeze(parseScopedByosKeyConfig(x))));
 const storage=Object.freeze({review:Object.freeze({...config.storage.review}),managed,byos});
 const c=common(config.common,hostedRuntimeManifestDigest(buildDestinationManifest(managed,byos)));
 const verifyActor=config.verifyActor,authorizeDispatch=config.authorizeDispatch,frontend=base.allowedOrigin;
 let active=false,blocked=false;
 return Object.freeze({async fetch(request:Request,bindings:unknown,ctx:unknown):Promise<Response>{
  let response:Response|undefined;
  if(active||blocked)return unavailable(request,frontend);
  active=true;
  try{
   const u=new URL(request.url),route=storageRoute(u.pathname);
   if(u.origin!==API_ORIGIN||!route||request.signal.aborted)return unavailable(request,frontend);
   if(await c.assertPrivateBoundary()!==true)return fail();
   const target=Object.freeze({method:request.method,path:u.pathname,query:u.search});
   let verified:Readonly<VerifiedActor>|undefined;
   const authorize:Authorize=async(call,outbound,signal)=>{
    const s=call.scope;
    if(!verified||s.kind!==hostedStorageAdmission(target.path,target.method)||s.method!==target.method||s.path!==target.path||
      s.principalId!==verified.principalId||s.sessionId!==verified.sessionId||signal.aborted)return fail();
    if(await authorizeDispatch(call,outbound,verified,target,signal)!==true||signal.aborted)return fail();
    return true;
   };
   const owner=createHostedAnchoredPersistence(c.identity,c.stores,authorize,c.clock);
   const result=await owner.run(async owned=>{
    const runtime=compose(c,owned,'transfer',machine.url),broker=createHostedExecutionBroker(runtime.brokerConfig);
    const verify=async(token:string)=>{
     const a=actor(await verifyActor(token));
     if(verified&&!sameActor(verified,a))return fail();verified=a;return a;
    };
    const worker=createHostedTransferWorker(env,base,storage,verify,runtime.authority,broker,c.clock);
    if(!worker)return fail();
    response=await worker.fetch(request,bindings,ctx);
    await runtime.finish();
    return response;
   });
   if(result!==response||!(result instanceof Response))return fail();
   return result;
  }catch{blocked=true;if(response?.body)void response.body.cancel().catch(()=>{});return unavailable(request,frontend);}
  finally{active=false;}
 }});
}
export function createComposedHostedCleanup(config:CleanupConfig){
 const env=Object.freeze({...config.env}),machine=readWorkerMachineConfig(env,'cleanup'),s=config.storage;
 if(!machine||s.review.enabled!==true||!s.mode||!['byos','talaworks_managed'].includes(s.mode)||
 typeof config.verifyOperator!=='function'||typeof config.liveSession!=='function'||typeof config.verifyCanonicalTarget!=='function')return fail();
 const single=s.single&&Object.freeze(parseScopedByosKeyConfig(s.single)),multipart=s.multipart&&Object.freeze(parseScopedByosKeyConfig(s.multipart));
 const dest=single??multipart;
 if(!dest||single&&multipart&&(single.destinationId!==multipart.destinationId||destinationFingerprint(s.mode,single)!==destinationFingerprint(s.mode,multipart)))return fail();
 const inventory=s.transferInventory;
 if(!inventory)return fail();
 const storage=Object.freeze({review:Object.freeze({...s.review}),mode:s.mode,single,multipart,
  transferInventory:Object.freeze({subject:inventory.subject,keyIds:Object.freeze([...inventory.keyIds])})});
 const c=common(config.common,hostedRuntimeManifestDigest([{destinationId:dest.destinationId,mode:s.mode,fingerprint:destinationFingerprint(s.mode,dest)}]));
 const {verifyOperator,liveSession,verifyCanonicalTarget}=config;
 let active=false,blocked=false;
 return Object.freeze({async invoke(jobId:string,token:string,signal:AbortSignal){
  if(active||blocked||!uuid(jobId)||!signal||signal.aborted)return fail();
  active=true;
  try{
   if(await c.assertPrivateBoundary()!==true)return fail();
   // Validate private assertion before acquiring the nonexpiring owner.
   const assertion=await verifyOperator(token);
   if(assertion.jobId!==jobId||signal.aborted)return fail();
   let authorized:Authorize|undefined;
   const owner=createHostedAnchoredPersistence(c.identity,c.stores,async(...args)=>{
    if(!authorized)return fail();return authorized(...args);
   },c.clock);
   return await owner.run(async owned=>{
    const runtime=compose(c,owned,'cleanup',machine.url),jobs=createPrivateCleanupJobs(c.identity.authorityId,c.identity.epoch,owned.stores.jobs,c.clock);
    authorized=createCleanupDispatchAuthorization({jobs,intentKey:c.intentKey,project:machine.url,liveSession,verifyCanonicalTarget,clock:c.clock});
    const authorization=await createPrivateCleanupAuthorization(token,verifyOperator,jobs,liveSession,runtime.authority.observeActive,c.clock);
    const worker=createHostedCleanupWorker(env,storage,runtime.authority,createHostedCleanupExecutionBroker(runtime.brokerConfig),authorization,c.clock);
    if(!worker)return fail();
    const result=await worker.invoke(jobId,signal);
    await runtime.finish();return result;
   });
  }catch{blocked=true;return fail();}finally{active=false;}
 }});
}
