// Closed operator orchestration over injected ports. No provider transport,
// route, job creation, deletion, publication, retry or capacity release.
import {storageId as id} from './user-storage-repository-scope.ts';
import type {VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
const fail=():never=>{throw Error('USER_RECOVERY_UNCONFIRMED');};
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const opaque=(x:unknown):x is string=>typeof x==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(x);
const record=(x:unknown):x is Record<string,unknown>=>!!x&&typeof x==='object'&&!Array.isArray(x);
export type RecoveryEvidence=Readonly<{p_operation:string;p_intent:string;p_provider:string;p_digest:string}>;
export type RecoveryOperatorPort=Readonly<{
 open:(jobId:string,assertion:string,signal:AbortSignal)=>Promise<unknown>;
 observe:(jobId:string,assertion:string,evidence:RecoveryEvidence,signal:AbortSignal)=>Promise<unknown>;
}>;
export function createUserRecoveryCoordinator(input:Readonly<{
 actor:VerifiedActor;verify:()=>Promise<VerifiedActor>;destination:RuntimeDestination;
 port:RecoveryOperatorPort;
 inspect:(work:Readonly<Record<string,unknown>>,jobId:string,signal:AbortSignal)=>Promise<unknown>;
}>){
 const actor=Object.freeze({...input.actor}),destination=Object.freeze({...input.destination});
 if(!id(actor.principalId)||!id(actor.sessionId)||!id(destination.destinationId)||!hash(destination.fingerprint)||
 !['talaworks_managed','byos'].includes(destination.mode)||typeof input.verify!=='function'||
 typeof input.port?.open!=='function'||typeof input.port.observe!=='function'||typeof input.inspect!=='function')return fail();
 let used=false;
 return async(jobId:string,signal:AbortSignal)=>{
  if(used||!id(jobId)||signal.aborted)return fail();used=true;
  async function live(){
   if(signal.aborted)return fail();
   const current=await input.verify();
   if(signal.aborted||current?.principalId!==actor.principalId||current?.sessionId!==actor.sessionId)return fail();
  }
  await live();
  const assertion=crypto.randomUUID();
  const raw=await input.port.open(jobId,assertion,signal);
  if(!record(raw)||raw.jobId!==jobId||raw.action!=='inspect'||raw.destinationId!==destination.destinationId||
   raw.fingerprint!==destination.fingerprint||raw.mode!==destination.mode||raw.cleanupKey!==null||raw.generation!==null||
   !id(raw.attemptId)||!id(raw.objectId)||!id(raw.reservationId)||!record(raw.operation)||
   !id(raw.operation.operationId)||!hash(raw.operation.intentDigest)||
   typeof raw.jobExpiresAt!=='number'||!Number.isSafeInteger(raw.jobExpiresAt)||raw.jobExpiresAt<=Date.now()||signal.aborted)return fail();
  const operationId=raw.operation.operationId,intent=raw.operation.intentDigest,expires=raw.jobExpiresAt;
  await live();
  const evidence=await input.inspect(Object.freeze(structuredClone(raw)),jobId,signal);
  if(!record(evidence)||Object.keys(evidence).sort().join(',')!=='p_digest,p_intent,p_operation,p_provider'||
   evidence.p_operation!==operationId||evidence.p_intent!==intent||!opaque(evidence.p_provider)||!hash(evidence.p_digest)||
   signal.aborted||Date.now()>=expires)return fail();
  const positive=Object.freeze({p_operation:operationId,p_intent:intent,p_provider:evidence.p_provider,p_digest:evidence.p_digest});
  await live();
  if(Date.now()>=expires||await input.port.observe(jobId,assertion,positive,signal)!==true||signal.aborted)return fail();
  return Object.freeze({status:'observed-held' as const});
 };
}
