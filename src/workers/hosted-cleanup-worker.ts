// Source-only private cleanup invocation. No fetch handler, public route,
// scheduler, target enumeration or automatic retry. Do not register until
// real operator authorization, fenced transport and evidence are available.
import {createCleanupAdmissionLifecycle} from './admission-lifecycle.ts';
import {createWorkerHostedCleanupRuntime,type WorkerCleanupRuntimeConfig} from './hosted-cleanup-runtime.ts';
import type {HostedCleanupBroker,HostedCleanupKind} from './hosted-execution-broker.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';

type Authority=Parameters<typeof createCleanupAdmissionLifecycle>[0];
type Job=Readonly<{jobId:string;kind:HostedCleanupKind;targetId:string;actor:VerifiedActor}>;
export type PrivateCleanupAuthorization=Readonly<{
 // Must authenticate the current private invocation and check live operator
 // authority for the exact persisted job. Never trust supplied actor IDs.
 resolve:(jobId:string)=>Promise<Job>;
 // Durably bind an unused approved job to the active cleanup lease and
 // exact target. Deny replay, competing/overlapping execution or stale jobs.
 // This record must be available to the independent execution verifier.
 bindLease:(job:Job,lease:Readonly<AdmissionLease>)=>Promise<true>;
}>;
type Result=Readonly<
 {status:'released'}|
 {status:'recovered'|'no_pending_operation'|'verified_absent';capacityReleased:false}|
 {status:'released';capacityReleased:true}
>;
const fail=():never=>{throw Error('HOSTED_CLEANUP_UNCONFIRMED');};
const denyFetch:typeof fetch=async()=>fail();
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const exact=(x:unknown,keys:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===keys;
function pin(j:Job,id:string):Job{
 if(!exact(j,'actor,jobId,kind,targetId')||j.jobId!==id||!uuid(j.targetId)||
    !['applicant','output','multipart'].includes(j.kind)||!exact(j.actor,'principalId,sessionId')||
    !uuid(j.actor.principalId)||!uuid(j.actor.sessionId))return fail();
 return Object.freeze({jobId:j.jobId,kind:j.kind,targetId:j.targetId,
  actor:Object.freeze({principalId:j.actor.principalId,sessionId:j.actor.sessionId})});
}
function same(a:Job,b:Job){
 return a.jobId===b.jobId&&a.kind===b.kind&&a.targetId===b.targetId&&
  a.actor.principalId===b.actor.principalId&&a.actor.sessionId===b.actor.sessionId;
}
export function createHostedCleanupWorker(
 env:Readonly<Record<string,unknown>>,config:WorkerCleanupRuntimeConfig,
 authority:Authority,broker:HostedCleanupBroker,authorization:PrivateCleanupAuthorization,clock=Date.now
){
 if(typeof broker?.run!=='function'||typeof authorization?.resolve!=='function'||
    typeof authorization.bindLease!=='function'||typeof clock!=='function')return fail();
 // Configuration admission only. No usable provider transport until a
 // broker callback; the existing runtime enforces distinct cleanup keys.
 const configured=createWorkerHostedCleanupRuntime(env,config,denyFetch);
 if(!configured)return null;
 let active=false;
 return Object.freeze({async invoke(jobId:string,signal:AbortSignal):Promise<Result>{
  if(!uuid(jobId)||!signal||signal.aborted||active)return fail();
  active=true;
  try{
   const job=pin(await authorization.resolve(jobId),jobId);
   if(!configured.capabilities[job.kind]||signal.aborted)return fail();
   const verify=async()=>{
    const actual=pin(await authorization.resolve(jobId),jobId);
    if(!same(actual,job))return fail();
    return actual.actor;
   };
   const admit=createCleanupAdmissionLifecycle(authority,verify,clock);
   return await admit(signal,async(lease,deadline)=>{
    if(lease.kind!=='cleanup'||lease.phase!=='active'||deadline.aborted||
       lease.principalId!==job.actor.principalId||lease.sessionId!==job.actor.sessionId)return fail();
    if(await authorization.bindLease(job,lease)!==true||deadline.aborted)return fail();
    // Broker receives a private, exact job reference. The operator identity
    // owns admission; the separate cleanup machine owns provider RPCs.
    let entered=false,open=true,result:Result|undefined,completion:Response|undefined;
    try{
     const response=await broker.run(Object.freeze({lease,jobId,kind:job.kind,targetId:job.targetId}),deadline,async transport=>{
      if(!open||entered||deadline.aborted||typeof transport!=='function')return fail();
      entered=true;
      const runtime=createWorkerHostedCleanupRuntime(env,config,transport);
      if(!runtime)return fail();
      if(job.kind==='multipart'){
       if(!runtime.multipart)return fail();
       const value=await runtime.multipart(job.targetId,deadline);
       if(value.status==='released'&&value.capacityReleased===true)result=Object.freeze({status:'released',capacityReleased:true});
       else if(value.capacityReleased===false&&['recovered','no_pending_operation','verified_absent'].includes(value.status))
        result=Object.freeze({status:value.status,capacityReleased:false});
       else return fail();
      }else{
       const operation=job.kind==='applicant'?runtime.applicant:runtime.output;
       if(!operation)return fail();
       const value=await operation(job.targetId,deadline);
       if(value.status!=='released')return fail();
       result=Object.freeze({status:'released'});
      }
      if(deadline.aborted)return fail();
      // Redacted result only; canonical receipt remains in domain storage.
      completion=Response.json(result,{headers:{'cache-control':'no-store'}});
      return completion;
     });
     if(!entered||!result||response!==completion||deadline.aborted)return fail();
     void response.body?.cancel().catch(()=>{});
     // Outer admission still requires its independent settlement verifier.
     return result;
    }finally{open=false;}
   });
  }catch{return fail();}
  finally{active=false;}
 }});
}
