import type {WorkflowAbsenceBinding} from './workflow-attachment-absence.ts';

type Job=Readonly<{deletionId:string;checkId:string;reservationId:string}>;
type Target=Job&Readonly<{destinationId:string;mode:'talaworks_managed'|'byos';fingerprint:string;
 objectId:string;generation:string;attemptId:string;bytes:number}>;
type Receipt=Job&Readonly<{state:'released';bytes:number}>;
export interface FrozenCleanupRepository {
 // Only trusted repositories may supply physical coordinates or attest absence.
 target(job:Job):Promise<unknown>;
 // Recheck current owner, gate, latest clearance and exact target under lock.
 settle(target:Target):Promise<unknown>;
}
const fail=():never=>{throw Error('FROZEN_CLEANUP_UNCONFIRMED');};
const uuid=(v:unknown)=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const jobKeys=['deletionId','checkId','reservationId'] as const;
function exact(raw:unknown,keys:readonly string[]){
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).length!==keys.length||!keys.every(k=>Object.hasOwn(raw,k)))return fail();
 return raw as Record<string,unknown>;
}
function pin(raw:unknown,job:Job):Target{
 const r=exact(raw,[...jobKeys,'destinationId','mode','fingerprint','objectId','generation','attemptId','bytes']);
 if(jobKeys.some(k=>r[k]!==job[k])||!uuid(r.destinationId)||!uuid(r.objectId)||!uuid(r.attemptId)||
  (r.mode!=='talaworks_managed'&&r.mode!=='byos')||typeof r.fingerprint!=='string'||!/^[a-f0-9]{64}$/.test(r.fingerprint)||
  typeof r.generation!=='string'||!/^[a-zA-Z0-9._-]{1,512}$/.test(r.generation)||
  typeof r.bytes!=='number'||!Number.isSafeInteger(r.bytes)||r.bytes<1||r.bytes>10485760)return fail();
 return Object.freeze({...r}) as Target;
}
// Read-only provider interface. No deletion, retry or assumption that a
// missing generation implies that the entire physical object is absent.
export async function verifyFrozenCharge(repo:FrozenCleanupRepository,binding:WorkflowAbsenceBinding,
 input:Job,signal:AbortSignal):Promise<Receipt>{
 try{
  const job=Object.freeze({...exact(input,jobKeys)}) as Job;
  if(signal.aborted||!jobKeys.every(k=>uuid(job[k])))return fail();
  const {destinationId,mode,fingerprint,store}=binding;
  const target=pin(await repo.target(job),job);
  const current=()=>!signal.aborted&&target.destinationId===destinationId&&target.mode===mode&&
   target.fingerprint===fingerprint&&binding.store===store&&store.destinationId===destinationId&&
   binding.destinationId===destinationId&&binding.mode===mode&&binding.fingerprint===fingerprint;
  if(!current())return fail();
  const ref=Object.freeze({objectId:target.objectId,generation:target.generation});
  if(await store.verifyAbsent(ref,signal)!=='verified_absent'||!current())return fail();
  const receipt=exact(await repo.settle(target),[...jobKeys,'state','bytes']);
  if(signal.aborted||jobKeys.some(k=>receipt[k]!==job[k])||receipt.state!=='released'||receipt.bytes!==target.bytes)return fail();
  return Object.freeze({...job,state:'released',bytes:target.bytes});
 }catch{return fail();}
}
