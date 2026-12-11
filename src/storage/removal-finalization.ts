// Private server-only orchestration. Inject trusted administrative ports.
// No public route, credentials, automatic retry or deletion replay.
import type {SpentRemoval,RemovalObservation} from './exact-version-removal.ts';
const fail=():never=>{throw Error('REMOVAL_FINALIZATION_UNCONFIRMED');};
type Ports=Readonly<{
 spend:(jobId:string,writerAssuranceRef:string)=>Promise<SpentRemoval>;
 remove:(dispatch:SpentRemoval,signal:AbortSignal)=>Promise<RemovalObservation>;
 record:(jobId:string,dispatchId:string,digest:string|null,observed:boolean)=>Promise<void>;
}>;
export function createRemovalFinalization(ports:Ports){
 if(!ports||typeof ports.spend!=='function'||typeof ports.remove!=='function'||typeof ports.record!=='function')return fail();
 const {spend,remove,record}=ports;
 return async(jobId:string,writerAssuranceRef:string,signal:AbortSignal)=>{
  const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
  if(!uuid.test(jobId)||!/^[A-Za-z0-9._:-]{1,160}$/.test(writerAssuranceRef)||signal.aborted)return fail();
  const dispatch=Object.freeze({...await spend(jobId,writerAssuranceRef)});
  if(dispatch.jobId!==jobId||!uuid.test(dispatch.dispatchId))return fail();
  let evidence:RemovalObservation={status:'unknown'};
  if(!signal.aborted){try{evidence=await remove(dispatch,signal);}catch{/* retain the charge */}}
  if(!evidence||evidence.status!=='observed'||! /^[a-f0-9]{64}$/.test(evidence.digest)||signal.aborted){
   await record(jobId,dispatch.dispatchId,null,false);
   return Object.freeze({status:'unknown' as const});
  }
  // Record and release share a single SQL transaction. A lost response
  // remains an unknown finalization; never replay the provider mutation.
  await record(jobId,dispatch.dispatchId,evidence.digest,true);
  return Object.freeze({status:'released' as const});
 };
}
