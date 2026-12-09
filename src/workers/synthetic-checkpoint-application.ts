// Unregistered synthetic-only checkpoint application. All participating
// stores must have a single exclusive caller, including ordinary operations,
// reads that mutate state, restore and recovery. The witness pending ticket
// serializes cooperating applications, NOT arbitrary writers or hosted I/O.
// No real provider, production admission grant, release or resume path.
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
import {inspectSyntheticCheckpoint,planSyntheticQuarantine,type RecoveryCheckpointBytes} from './synthetic-witness-checkpoint.ts';
import {createRecoveryWitness,recoveryWitnessVector,type WitnessHead,type WitnessPending} from './monotonic-recovery-witness.ts';
import {newAdmissionState,type AdmissionPolicy} from './distributed-storage-admission.ts';
type Config=Readonly<{authorityId:string;epoch:number;policy:AdmissionPolicy}>;
type Domain=keyof RecoveryCheckpointBytes;
type Stores=Readonly<Record<Domain,AdmissionPersistence>>;
type Witness=Pick<ReturnType<typeof createRecoveryWitness>,'compare'|'prepare'|'advance'|'inspect'>;
const fail=():never=>{throw Error('SYNTHETIC_CHECKPOINT_APPLICATION_UNAVAILABLE');};
const domains=['execution','admission','journal'] as const;
const equal=(a:unknown,b:unknown)=>JSON.stringify(a)===JSON.stringify(b);
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
async function access(store:AdmissionPersistence,expected?:string,successor?:string){
 let value:string|undefined,called=false,closed=false;
 try{
  await store.transaction(tx=>{
   if(called||closed)return fail();called=true;
   const raw=tx.read();
   if(typeof raw!=='string'||raw.length===0||raw.length>32768||new TextEncoder().encode(raw).length>32768)return fail();
   if(expected!==undefined&&raw!==expected)return fail();
   value=raw;
   // Existing port requires one read/write in a transaction. A read
   // writes identical bytes; it is not an admission inspect transition.
   tx.write(successor??raw);
  });
  if(!called||value===undefined)return fail();return value;
 }finally{closed=true;}
}
export function createSyntheticCheckpointApplication(config:Config,stores:Stores,witness:Witness){
 if(!exact(config,'authorityId,epoch,policy')||!exact(stores,'admission,execution,journal')||domains.some(k=>typeof stores[k]?.transaction!=='function')||new Set(domains.map(k=>stores[k])).size!==3||typeof witness?.prepare!=='function'||typeof witness?.advance!=='function'||typeof witness?.compare!=='function'||typeof witness?.inspect!=='function')return fail();
 const c=Object.freeze({...config,policy:newAdmissionState(config.policy,0).policy});
 const ports=Object.freeze({...stores});
 let busy=false,failed=false;
 async function read():Promise<RecoveryCheckpointBytes>{
  const execution=await access(ports.execution),admission=await access(ports.admission),journal=await access(ports.journal);
  return Object.freeze({admission,journal,execution});
 }
 return Object.freeze({
  async applyQuarantine(expected:WitnessHead,transitionId:string,barrierId:string,now:number){
   if(busy||failed)return fail();busy=true;
   try{
    // Read-only preflight is not an executable permit. The caller still
    // owns the exclusive fixture boundary for this whole invocation.
    const old=await read(),plan=await planSyntheticQuarantine(c,old,transitionId,barrierId,now);
    const ticket=await witness.prepare(expected,plan.before,plan.after,transitionId);
    const prepared=await witness.inspect();
    if(!equal(prepared.pending,ticket)||!equal(prepared.head,expected)||!equal(ticket.successor.vector,plan.after)||ticket.successor.transitionId!==transitionId)return fail();
    // Never overwrite a changed snapshot. Check the complete expected
    // prefix before each CAS and after the last. A crash leaves the
    // durable witness pending; no subsequent apply can clear it.
    let prefix=old;
    for(const domain of domains){
     if(!equal(await read(),prefix))return fail();
     const state=await witness.inspect();
     if(!equal(state.pending,ticket)||!equal(state.head,expected))return fail();
     await access(ports[domain],prefix[domain],plan.successor[domain]);
     prefix=Object.freeze({...prefix,[domain]:plan.successor[domain]});
    }
    const observed=await read();
    if(!equal(observed,plan.successor))return fail();
    const validated=inspectSyntheticCheckpoint(c,observed);
    if(validated.phase!=='quarantined-frozen'||!equal(validated.vector,plan.after))return fail();
    const advanced=await witness.advance(ticket,validated.vector);
    if(!equal(advanced.head,ticket.successor))return fail();
    // Compare again using trusted reads; this still does not prove a
    // cross-store atomic snapshot against nonparticipating writers.
    const final=inspectSyntheticCheckpoint(c,await read());
    const matched=await witness.compare(advanced.head,final.vector);
    return Object.freeze({code:'quarantined-frozen-not-dispatchable' as const,head:matched.head});
   }catch{failed=true;return fail();}finally{busy=false;}
  }
  // No automatic resumption, cancellation, rollback, release or epoch bump.
 });
}
