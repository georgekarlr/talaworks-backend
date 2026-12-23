// Unregistered synthetic anchor. A separate trusted, rollback-protected
// persistence domain is REQUIRED. A second SQLite file only models it.
// The anchor is prepared FIRST, then the witness, before operational
// writes; advance witness FIRST, then anchor. All failures stop; no repair,
// cancellation, reset, bootstrap, epoch migration or provider grants.
// All users must use the adapter, and exclusive operational access remains
// required; a compare result is never a capability or a distributed lock.
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
import {checkedWitnessHead,checkedWitnessSuccessor,witnessHeadDigest,type WitnessIdentity,type WitnessHead,type WitnessPending,type WitnessVector,type createRecoveryWitness} from './monotonic-recovery-witness.ts';
type AnchorRecord=Readonly<{version:1;head:WitnessHead;pending:WitnessPending|null}>;
type Witness=ReturnType<typeof createRecoveryWitness>;
const fail=():never=>{throw Error('RECOVERY_WITNESS_ANCHOR_UNAVAILABLE');};
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const eq=(a:unknown,b:unknown)=>JSON.stringify(a)===JSON.stringify(b);
function pending(old:WitnessHead,input:WitnessPending,id:WitnessIdentity):WitnessPending{
 if(!exact(input,'priorDigest,successor')||input.priorDigest!==witnessHeadDigest(old,id))return fail();
 return Object.freeze({priorDigest:input.priorDigest,successor:checkedWitnessSuccessor(old,input.successor,id)});
}
function decode(raw:unknown,id:WitnessIdentity):AnchorRecord{
 if(typeof raw!=='string'||raw.length>8192)return fail();
 const r=JSON.parse(raw) as AnchorRecord;
 if(!exact(r,'head,pending,version')||r.version!==1)return fail();
 const head=checkedWitnessHead(r.head,id);
 const checked=Object.freeze({version:1 as const,head,pending:r.pending===null?null:pending(head,r.pending,id)});
 if(JSON.stringify(checked)!==raw)return fail();
 return checked;
}
// Offline genesis only; never accept an arbitrary historical head as seed.
export function initialRecoveryAnchor(id:WitnessIdentity,genesis:WitnessHead){
 const h=checkedWitnessHead(genesis,id);if(h.sequence!==0)return fail();
 return JSON.stringify({version:1,head:h,pending:null});
}
export function createRecoveryAnchor(identity:WitnessIdentity,store:AdmissionPersistence){
 const id=Object.freeze({...identity});
 if(typeof store?.transaction!=='function')return fail();
 async function change<T>(fn:(r:AnchorRecord)=>{value:T;next:AnchorRecord}):Promise<T>{
  let result:{value:T;next:AnchorRecord}|undefined,called=false,closed=false;
  try{
   await store.transaction(tx=>{
    if(called||closed)return fail();called=true;
    result=fn(decode(tx.read(),id));
    const raw=JSON.stringify(result.next);decode(raw,id);tx.write(raw);
   });
   if(!called||!result)return fail();return result.value;
  }catch{return fail();}finally{closed=true;}
 }
 return Object.freeze({
  inspect:()=>change(r=>({value:r,next:r})),
  async prepare(expected:WitnessHead,input:WitnessPending){
   const old=checkedWitnessHead(expected,id),p=pending(old,input,id);
   return change(r=>{
    if(r.pending||!eq(r.head,old))return fail();
    return {value:p,next:{...r,pending:p}};
   });
  },
  async advance(expected:WitnessHead,input:WitnessPending,observed:WitnessHead){
   const old=checkedWitnessHead(expected,id),p=pending(old,input,id),actual=checkedWitnessHead(observed,id);
   return change(r=>{
    if(!eq(r.head,old)||!eq(r.pending,p)||!eq(actual,p.successor))return fail();
    return {value:actual,next:{...r,head:actual,pending:null}};
   });
  }
 });
}
type Anchor=ReturnType<typeof createRecoveryAnchor>;
export function createAnchoredRecoveryWitness(identity:WitnessIdentity,witness:Witness,anchor:Anchor):Witness{
 const id=Object.freeze({...identity});
 let busy=false,failed=false;
 // Read twice on the anchor side. This is a diagnostic consistency
 // observation, NOT atomic across stores or proof against arbitrary writes.
 async function consistent(){
  const a=await anchor.inspect(),w=await witness.inspect(),b=await anchor.inspect();
  if(!eq(a,b)||!eq(a.head,w.head)||!eq(a.pending,w.pending))return fail();
  checkedWitnessHead(w.head,id);
  return w;
 }
 async function guarded<T>(work:()=>Promise<T>):Promise<T>{
  if(busy||failed)return fail();busy=true;
  try{return await work();}catch{failed=true;return fail();}finally{busy=false;}
 }
 return Object.freeze({
  async inspect(){return consistent();}, // allows exact matching pending diagnostics
  async compare(expected:WitnessHead,observed:WitnessVector){
   return guarded(async()=>{
    const before=await consistent();
    if(before.pending)return fail();
    const result=await witness.compare(expected,observed);
    const after=await consistent();
    if(after.pending||!eq(before,after)||!eq(result.head,after.head))return fail();
    return result;
   });
  },
  async prepare(expected:WitnessHead,observed:WitnessVector,successor:WitnessVector,transitionId:string){
   // Pin caller input synchronously before any awaits.
   const old=checkedWitnessHead(expected,id);
   const n=checkedWitnessSuccessor(old,{...old,sequence:old.sequence+1,previousDigest:witnessHeadDigest(old,id),transitionId,vector:successor},id);
   const p=pending(old,{priorDigest:n.previousDigest!,successor:n},id);
   const v=Object.freeze({...observed});
   return guarded(async()=>{
    const before=await consistent();
    if(before.pending||!eq(before.head,old))return fail();
    await witness.compare(old,v);
    const prepared=await anchor.prepare(old,p);
    if(!eq(prepared,p))return fail();
    const ticket=await witness.prepare(old,v,n.vector,transitionId);
    if(!eq(ticket,p))return fail();
    const after=await consistent();
    if(!eq(after.head,old)||!eq(after.pending,p))return fail();
    return ticket;
   });
  },
  async advance(input:WitnessPending,observed:WitnessVector){
   // Copy bounded typed fields before awaiting. Validate chain against
   // persisted prior head inside the guarded invocation.
   if(!exact(input,'priorDigest,successor'))return fail();
   const ticket=Object.freeze({priorDigest:input.priorDigest,successor:checkedWitnessHead(input.successor,id)}),v=Object.freeze({...observed});
   return guarded(async()=>{
    const before=await consistent(),p=pending(before.head,ticket,id);
    if(!eq(before.pending,p))return fail();
    const result=await witness.advance(p,v);
    if(!eq(result.head,p.successor))return fail();
    const actual=await witness.inspect();
    if(actual.pending||!eq(actual.head,p.successor))return fail();
    const advanced=await anchor.advance(before.head,p,actual.head);
    if(!eq(advanced,p.successor))return fail();
    const after=await consistent();
    if(after.pending||!eq(after.head,p.successor))return fail();
    return result;
   });
  }
 });
}
