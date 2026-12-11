// Request-owned repository scope. No transport construction or provider access.
import type {RuntimeDestination} from './destination-manifest.ts';
import type {VerifiedActor} from './transfer-repository.ts';
export type VerifyStorageActor=()=>Promise<VerifiedActor>;
export const storageId=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const fail=():never=>{throw Error('USER_STORAGE_SCOPE_UNAVAILABLE');};
export function createStorageRepositoryScope(verify:VerifyStorageActor,manifest:readonly RuntimeDestination[],expected:VerifiedActor,signal:AbortSignal){
 if(typeof verify!=='function'||!storageId(expected?.principalId)||!storageId(expected?.sessionId)||signal.aborted||
  !Array.isArray(manifest)||manifest.length<1||manifest.length>32)return fail();
 const actor=Object.freeze({principalId:expected.principalId,sessionId:expected.sessionId});
 const bound=Object.freeze(manifest.map(x=>{
  if(!x||!storageId(x.destinationId)||!['talaworks_managed','byos'].includes(x.mode)||
   typeof x.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(x.fingerprint))return fail();
  return Object.freeze({destinationId:x.destinationId,mode:x.mode,fingerprint:x.fingerprint});
 }));
 const ids=new Set(bound.map(x=>x.destinationId));
 if(ids.size!==bound.length)return fail();
 let active=false;
 async function argumentsFor(){
  if(signal.aborted)return fail();
  const current=await verify();
  if(signal.aborted||current?.principalId!==actor.principalId||current?.sessionId!==actor.sessionId)return fail();
  return {p_actor:actor.principalId,p_session:actor.sessionId,p_manifest:bound};
 }
 async function run<T>(work:()=>Promise<T>){
  if(active||signal.aborted)return fail();
  active=true;
  try{const result=await work();if(signal.aborted)return fail();return result;}finally{active=false;}
 }
 return Object.freeze({argumentsFor,run,hasDestination:(id:string)=>ids.has(id)});
}
export type StorageRepositoryScope=ReturnType<typeof createStorageRepositoryScope>;
