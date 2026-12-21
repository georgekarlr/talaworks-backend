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
function jobFrom(input:Job,signal:AbortSignal):Job{
 const job=Object.freeze({...exact(input,jobKeys)}) as Job;
 if(signal.aborted||!jobKeys.every(k=>uuid(job[k])))return fail();
 return job;
}
function receiptFrom(raw:unknown,job:Job,signal:AbortSignal,expectedBytes?:number):Receipt{
 const r=exact(raw,[...jobKeys,'state','bytes']);
 if(signal.aborted||jobKeys.some(k=>r[k]!==job[k])||r.state!=='released'||typeof r.bytes!=='number'||
  !Number.isSafeInteger(r.bytes)||r.bytes<1||r.bytes>10485760||expectedBytes!==undefined&&r.bytes!==expectedBytes)return fail();
 return Object.freeze({...job,state:'released',bytes:r.bytes});
}

// After a restart, recover the durable receipt using the original three IDs.
// A missing receipt never authorizes a retry or a storage credit.
export async function recoverFrozenCharge(repo:{lookup(job:Job):Promise<unknown>},input:Job,signal:AbortSignal):Promise<Receipt|null>{
 try{
  const job=jobFrom(input,signal);
  const raw=await repo.lookup(job);
  if(signal.aborted)return fail();
  return raw===null?null:receiptFrom(raw,job,signal);
 }catch{return fail();}
}

// Read-only provider interface. No deletion, retry or assumption that a
// missing generation implies that the entire physical object is absent.
export async function verifyFrozenCharge(repo:FrozenCleanupRepository,binding:WorkflowAbsenceBinding,
 input:Job,signal:AbortSignal):Promise<Receipt>{
 try{
  const job=jobFrom(input,signal);
  const {destinationId,mode,fingerprint,store}=binding;
  const target=pin(await repo.target(job),job);
  const current=()=>!signal.aborted&&target.destinationId===destinationId&&target.mode===mode&&
   target.fingerprint===fingerprint&&binding.store===store&&store.destinationId===destinationId&&
   binding.destinationId===destinationId&&binding.mode===mode&&binding.fingerprint===fingerprint;
  if(!current())return fail();
  const ref=Object.freeze({objectId:target.objectId,generation:target.generation});
  if(await store.verifyAbsent(ref,signal)!=='verified_absent'||!current())return fail();
  return receiptFrom(await repo.settle(target),job,signal,target.bytes);
 }catch{return fail();}
}
