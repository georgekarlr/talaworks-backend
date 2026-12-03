import {confirmMultipartAbsence,parseCleanupWork,sameCleanupWork,type CleanupWork,type MultipartCleanupRepository} from './multipart-cleanup.ts';
import {parseRecoveryWork,recoverMultipartOperation,releaseMultipartCapacity,type MultipartRecoveryRepository,type ReleaseReceipt} from './multipart-recovery.ts';
import type {CleanupBinding} from './byos-cleanup-config.ts';
import type {createB2MultipartCleanupStore} from './b2-multipart-cleanup-store.ts';
const fail=():never=>{throw Error('MULTIPART_CLEANUP_WORKER_UNCONFIRMED');};
const id=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
export type CleanupStepResult={status:'recovered'|'no_pending_operation'|'verified_absent';capacityReleased:false}|{status:'released';capacityReleased:true;receipt:ReleaseReceipt};
// Private server-only composition. The concrete factory owns the physical
// binding and repository creation; the injected seam is for focused tests.
export function createMultipartCleanupCoordinator(binding:CleanupBinding,cleanup:MultipartCleanupRepository,recovery:MultipartRecoveryRepository,store:ReturnType<typeof createB2MultipartCleanupStore>){
 const bound=Object.freeze({...binding});
 if(!id(bound.destinationId)||!/^[a-f0-9]{64}$/.test(bound.fingerprint)||!(bound.mode==='byos'||bound.mode==='talaworks_managed')||store.destinationId!==bound.destinationId)return fail();
 let active=false;
 function scope(w:CleanupWork,sessionId:string){
  if(w.target.sessionId!==sessionId||w.target.destinationId!==bound.destinationId||w.mode!==bound.mode||w.fingerprint!==bound.fingerprint||store.destinationId!==bound.destinationId)return fail();
  return w;
 }
 return async(sessionId:string,signal=AbortSignal.timeout(60000)):Promise<CleanupStepResult>=>{
  if(!id(sessionId)||signal.aborted||active)return fail();
  active=true;
  try{
   const w=scope(parseCleanupWork(await cleanup.begin(sessionId)),sessionId);
   if(signal.aborted)return fail();
   if(w.action==='recovery_required'){
    // A fresh recovery target must still match the first acknowledged scope.
    // Recover at most one positive fact; do not chain recovery into deletion.
    const result=await recoverMultipartOperation(sessionId,{
     target:async sid=>{const r=parseRecoveryWork(await recovery.target(sid));scope(r.work,sessionId);if(!sameCleanupWork(w,r.work))return fail();return r;},
     record:(r,provider)=>recovery.record(r,provider),
     release:()=>fail()
    },store,signal);
    return {status:result.status,capacityReleased:false};
   }
   const confirmed=scope(await confirmMultipartAbsence(w,cleanup,store,signal),sessionId);
   // Keep acknowledged absence durable on abort, but do not start a new
   // capacity transaction. An explicit subsequent call resumes at confirmed.
   if(signal.aborted)return {status:'verified_absent',capacityReleased:false};
   const receipt=await releaseMultipartCapacity(confirmed,recovery);
   return {status:'released',capacityReleased:true,receipt};
  }catch{return fail();}
  finally{active=false;}
 };
}
