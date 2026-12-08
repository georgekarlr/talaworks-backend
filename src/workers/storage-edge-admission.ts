// Internal opt-in candidate only. No environment or public-header selection.
// The authority must have an independent settlement verifier. No successful
// response, elapsed deadline or local cancellation is itself such proof.
import {createAdmissionLifecycle} from './admission-lifecycle.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
import type {VerifiedActor} from '../storage/transfer-repository.ts';
type Authority=Parameters<typeof createAdmissionLifecycle>[0];
type Verify=()=>Promise<VerifiedActor>;
export type StorageEdgeAdmission=Readonly<{
 run:(kind:'read'|'write',actor:VerifiedActor,verify:Verify,signal:AbortSignal,work:(lease:Readonly<AdmissionLease>,signal:AbortSignal)=>Promise<Response>)=>Promise<Response>;
}>;
export function createStorageEdgeAdmission(authority:Authority,clock=Date.now):StorageEdgeAdmission{
 if(typeof authority?.apply!=='function'||typeof authority?.settle!=='function')throw Error('ADMISSION_EDGE_UNAVAILABLE');
 return Object.freeze({
  async run(kind,pinned,verify,signal,work){
   const expected=Object.freeze({principalId:pinned.principalId,sessionId:pinned.sessionId});
   const lifecycle=createAdmissionLifecycle(authority,async()=>{
    const actual=await verify();
    if(actual?.principalId!==expected.principalId||actual?.sessionId!==expected.sessionId)throw Error('ADMISSION_EDGE_UNAVAILABLE');
    return expected;
   },clock);
   let buffered:Response|undefined;
   try{
    return await lifecycle(kind,signal,async(lease,deadline)=>{
     buffered=await work(lease,deadline);
     // Error responses may follow an uncertain mutation. No generic HTTP
     // status-to-settlement mapping; retain/quarantine on any failure.
     if(!buffered.ok||deadline.aborted)throw Error('ADMISSION_EDGE_UNAVAILABLE');
     return buffered;
    });
   }catch(e){
    if(buffered?.body)void buffered.body.cancel().catch(()=>{});
    throw e;
   }
  }
 });
}
