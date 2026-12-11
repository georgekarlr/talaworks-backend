// Private source-only terminal reconciliation coordinator. Never mounted
// in ordinary user storage. The trusted cleanup adapter must use separate
// credentials and report positive delete acknowledgment + exact absence.
import {createHmac,randomUUID} from 'node:crypto';
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import {storageId} from './user-storage-repository-scope.ts';
const fail=():never=>{throw Error('WORKFLOW_REMOVAL_UNCONFIRMED');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const opaque=(v:unknown):v is string=>typeof v==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(v);
function exact(raw:unknown,keys:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();
 return raw as Record<string,unknown>;
}
export function parseWorkflowRemovalTarget(raw:unknown,jobId:string,destination:RuntimeDestination){
 const v=exact(raw,'attemptId,destinationId,expiresAt,fingerprint,generation,jobId,kind,mode,objectId,reservationId,sha256');
 if(v.jobId!==jobId||!storageId(jobId)||!storageId(v.attemptId)||!storageId(v.reservationId)||!storageId(v.objectId)||
 v.destinationId!==destination.destinationId||v.mode!==destination.mode||v.fingerprint!==destination.fingerprint||!opaque(v.generation)||
 (v.kind!=='final'&&v.kind!=='unfinished')||!hash(v.sha256)||typeof v.expiresAt!=='number'||!Number.isSafeInteger(v.expiresAt)||v.expiresAt<=Date.now())return fail();
 return Object.freeze({jobId,attemptId:v.attemptId,reservationId:v.reservationId,objectId:v.objectId,destinationId:destination.destinationId,
 mode:destination.mode,fingerprint:destination.fingerprint,generation:v.generation,kind:v.kind,sha256:v.sha256,expiresAt:v.expiresAt});
}
type Target=ReturnType<typeof parseWorkflowRemovalTarget>;
type Positive=Readonly<{generation:string;objectId:string;kind:Target['kind'];removalAcknowledged:true;exactAbsence:true;quiescenceDigest:string}>;
type Config=Readonly<{actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;signal:AbortSignal;destination:RuntimeDestination;intentKey:Uint8Array;
 target:(jobId:string,signal:AbortSignal)=>Promise<unknown>;
 spend:(jobId:string,operationId:string,intentDigest:string,signal:AbortSignal)=>Promise<unknown>;
 terminal:(jobId:string,operationId:string,intentDigest:string,generation:string,evidenceDigest:string,signal:AbortSignal)=>Promise<unknown>;
 // Trusted private adapter, not browser data. Must reject already absent,
 // ambiguous, unexpected versions, wrong session kind and any failure.
 remove:(target:Target,signal:AbortSignal)=>Promise<Positive>;
}>;
export function createWorkflowTerminalRemoval(config:Config){
 const actor=Object.freeze({...config.actor}),destination=Object.freeze({...config.destination}),{signal}=config;
 if(!storageId(actor.principalId)||!storageId(actor.sessionId)||!storageId(destination.destinationId)||!hash(destination.fingerprint)||
 !['talaworks_managed','byos'].includes(destination.mode)||!(config.intentKey instanceof Uint8Array)||config.intentKey.length!==32||config.intentKey.every(x=>x===0))return fail();
 let used=false;
 return async(jobId:string)=>{
  if(used||signal.aborted||!storageId(jobId))return fail();used=true;
  const key=new Uint8Array(config.intentKey);
  const mac=(x:unknown)=>createHmac('sha256',key).update(JSON.stringify(x)).digest('hex');
  async function live(expires?:number){
   const a=await config.verify();
   if(signal.aborted||a.principalId!==actor.principalId||a.sessionId!==actor.sessionId||expires!==undefined&&Date.now()>=expires)return fail();
  }
  try{
   await live();const target=parseWorkflowRemovalTarget(await config.target(jobId,signal),jobId,destination);
   const operationId=randomUUID(),intent=mac(['tw-workflow-removal-intent-v1',actor,target,operationId]);
   await live(target.expiresAt);
   if(await config.spend(jobId,operationId,intent,signal)!==true)return fail();
   await live(target.expiresAt);
   const evidence=exact(await config.remove(target,signal),'exactAbsence,generation,kind,objectId,quiescenceDigest,removalAcknowledged');
   if(!hash(evidence.quiescenceDigest)||evidence.removalAcknowledged!==true||evidence.kind!==target.kind||evidence.exactAbsence!==true||evidence.generation!==target.generation||evidence.objectId!==target.objectId)return fail();
   await live(target.expiresAt);
   if(await config.terminal(jobId,operationId,intent,target.generation,mac(['tw-workflow-removal-positive-v1',target,operationId,intent,evidence]),signal)!==true)return fail();
   await live();return Object.freeze({status:'removed' as const});
  }finally{key.fill(0);}
 };
}
