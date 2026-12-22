// Private, injected ports. A restart uses only recovery, never start().
import type {SpentRemoval} from './exact-version-removal.ts';
import {validId,observationDigest,validRemovalScope,type RecheckTarget} from './exact-version-inspection.ts';

type StartPorts=Readonly<{
 spend:(jobId:string,writerRef:string)=>Promise<SpentRemoval>;
 remove:(target:SpentRemoval,signal:AbortSignal)=>Promise<boolean>;
 acknowledge:(target:SpentRemoval)=>Promise<void>;
 unknown:(jobId:string,dispatchId:string)=>Promise<void>;
}>;
type CheckPorts=Readonly<{
 load:(jobId:string,dispatchId:string,writerRef:string)=>Promise<unknown>;
 inspect:(target:RecheckTarget,signal:AbortSignal)=>Promise<'exact'|'absent'|'inconclusive'>;
 settle:(jobId:string,dispatchId:string,writerRef:string,acknowledgedAt:string,inspectUntil:number,digest:string)=>Promise<void>;
}>;
const validRef=(ref:unknown)=>typeof ref==='string'&&/^[A-Za-z0-9._:-]{1,160}$/.test(ref);
const fail=():never=>{throw Error('OUTPUT_CLEANUP_UNCONFIRMED');};
const held=Object.freeze({status:'held' as const});
const released=Object.freeze({status:'released' as const});

export function createOutputCleanupStart({spend,remove,acknowledge,unknown}:StartPorts){
 return async(jobId:string,writerRef:string,signal:AbortSignal)=>{
  if(!validId(jobId)||!validRef(writerRef)||signal.aborted)return fail();
  const target=Object.freeze({...await spend(jobId,writerRef)});
  if(target.jobId!==jobId||!validRemovalScope(target)||!Number.isSafeInteger(target.expiresAt))return fail();
  let confirmed=false;
  try{confirmed=!signal.aborted&&Date.now()<target.expiresAt&&await remove(target,signal)===true;}catch{/* keep the charge */}
  if(!confirmed){
   await unknown(jobId,target.dispatchId);
   return Object.freeze({status:'unknown' as const,dispatchId:target.dispatchId});
  }
  // No fallback to unknown on a lost checkpoint reply. Read the durable
  // state before deciding what is still possible.
  await acknowledge(target);
  return Object.freeze({status:'pending' as const,dispatchId:target.dispatchId});
 };
}

export function createOutputCleanupRecovery({load,inspect,settle}:CheckPorts){
 return async(jobId:string,dispatchId:string,writerRef:string,signal:AbortSignal)=>{
  if(!validId(jobId)||!validId(dispatchId)||!validRef(writerRef)||signal.aborted)return fail();
  const raw=await load(jobId,dispatchId,writerRef);
  if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
  const w=Object.freeze({...raw}) as Record<string,unknown>;
  if(w.jobId!==jobId||w.dispatchId!==dispatchId)return fail();
  const keys=Object.keys(w).sort().join(',');
  if(w.state==='released'&&keys==='dispatchId,jobId,state')return released;
  if(keys!=='acknowledgedAt,attemptId,bytes,destinationId,dispatchId,fingerprint,generation,inspectUntil,jobId,mode,objectId,state'||
     (w.state!=='acknowledged'&&w.state!=='unconfirmed')||!Number.isSafeInteger(w.inspectUntil))return fail();
  if(w.state==='acknowledged'?(typeof w.acknowledgedAt!=='string'||!Number.isFinite(Date.parse(w.acknowledgedAt))):
     w.acknowledgedAt!==null)return fail();
  const target=w as RecheckTarget;
  if(!validRemovalScope(target))return fail();
  if(signal.aborted||Date.now()>=target.inspectUntil)return held;
  const result=await inspect(target,signal);
  if(signal.aborted||Date.now()>=target.inspectUntil)return held;
  if(result==='exact')return Object.freeze({status:'present' as const});
  if(result!=='absent')return held;
  if(target.state!=='acknowledged')return Object.freeze({status:'absent_unconfirmed' as const});
  await settle(jobId,dispatchId,writerRef,target.acknowledgedAt,target.inspectUntil,observationDigest(target));
  return released;
 };
}
