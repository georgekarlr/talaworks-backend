// Unregistered fixed-epoch witness candidate. Its dedicated persistence
// domain MUST survive independently of all observed stores. Not a provider
// grant, hosted witness, distributed lock, or automatic recovery mechanism.
// All snapshot bytes must be obtained by trusted internal readers, under
// an independently enforced barrier; a digest alone proves no cessation.
import {createHash} from 'node:crypto';
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
export type WitnessIdentity=Readonly<{authorityId:string;epoch:number}>;
export type WitnessVector=Readonly<{admissionDigest:string;journalDigest:string;executionDigest:string}>;
export type WitnessHead=Readonly<{authorityId:string;epoch:number;sequence:number;previousDigest:string|null;transitionId:string|null;vector:WitnessVector}>;
export type WitnessPending=Readonly<{priorDigest:string;successor:WitnessHead}>;
type RecordV1=Readonly<{version:1;head:WitnessHead;pending:WitnessPending|null}>;
const fail=():never=>{throw Error('RECOVERY_WITNESS_UNAVAILABLE');};
const exact=(x:unknown,keys:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===keys;
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
const integer=(x:unknown,min=0):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<Number.MAX_SAFE_INTEGER;
const digest=(s:string)=>createHash('sha256').update(s,'utf8').digest('hex');
const eq=(a:unknown,b:unknown)=>JSON.stringify(a)===JSON.stringify(b);
function identity(i:WitnessIdentity):WitnessIdentity{
 if(!exact(i,'authorityId,epoch')||!uuid(i.authorityId)||!integer(i.epoch,1))return fail();
 return Object.freeze({authorityId:i.authorityId,epoch:i.epoch});
}
function vector(v:WitnessVector):WitnessVector{
 if(!exact(v,'admissionDigest,executionDigest,journalDigest')||!hash(v.admissionDigest)||!hash(v.journalDigest)||!hash(v.executionDigest))return fail();
 return Object.freeze({admissionDigest:v.admissionDigest,journalDigest:v.journalDigest,executionDigest:v.executionDigest});
}
// Hash exact serialized bytes; NOT a semantic validator. Consumers must
// validate each domain's schema, scope, and invariant separately.
export function recoveryWitnessVector(raw:Readonly<{admission:string;journal:string;execution:string}>):WitnessVector{
 if(!exact(raw,'admission,execution,journal'))return fail();
 const bounded=(s:unknown)=>{if(typeof s!=='string'||s.length===0||s.length>32768||new TextEncoder().encode(s).length>32768)return fail();return digest(s);};
 return vector({admissionDigest:bounded(raw.admission),journalDigest:bounded(raw.journal),executionDigest:bounded(raw.execution)});
}
function head(h:WitnessHead,i:WitnessIdentity):WitnessHead{
 if(!exact(h,'authorityId,epoch,previousDigest,sequence,transitionId,vector')||h.authorityId!==i.authorityId||h.epoch!==i.epoch||!integer(h.sequence))return fail();
 if(h.sequence===0?(h.previousDigest!==null||h.transitionId!==null):(!hash(h.previousDigest)||!uuid(h.transitionId)))return fail();
 return Object.freeze({authorityId:i.authorityId,epoch:i.epoch,sequence:h.sequence,previousDigest:h.previousDigest,transitionId:h.transitionId,vector:vector(h.vector)});
}
function next(old:WitnessHead,n:WitnessHead,i:WitnessIdentity){
 const successor=head(n,i);
 if(successor.sequence!==old.sequence+1||successor.previousDigest!==digest(JSON.stringify(old))||eq(successor.vector,old.vector))return fail();
 return successor;
}
function decode(raw:unknown,i:WitnessIdentity):RecordV1{
 if(typeof raw!=='string'||raw.length>8192)return fail();
 const r=JSON.parse(raw) as RecordV1;
 if(!exact(r,'head,pending,version')||r.version!==1)return fail();
 const current=head(r.head,i);
 let pending:WitnessPending|null=null;
 if(r.pending!==null){
  if(!exact(r.pending,'priorDigest,successor')||r.pending.priorDigest!==digest(JSON.stringify(current)))return fail();
  pending=Object.freeze({priorDigest:r.pending.priorDigest,successor:next(current,r.pending.successor,i)});
 }
 const checked=Object.freeze({version:1 as const,head:current,pending});
 if(JSON.stringify(checked)!==raw)return fail();
 return checked;
}
// Canonical head and successor validation shared with the independent
// anchor. These helpers establish shape and chain linkage, not trust.
export function checkedWitnessHead(h:WitnessHead,i:WitnessIdentity){return head(h,identity(i));}
export function checkedWitnessSuccessor(old:WitnessHead,n:WitnessHead,i:WitnessIdentity){
 const pinned=identity(i);return next(head(old,pinned),n,pinned);
}
export function witnessHeadDigest(h:WitnessHead,i:WitnessIdentity){return digest(JSON.stringify(checkedWitnessHead(h,i)));}
// Explicit offline provisioning only. Never call on missing state.
export function initialRecoveryWitness(i:WitnessIdentity,v:WitnessVector){
 const pinned=identity(i);
 return JSON.stringify({version:1,head:head({...pinned,sequence:0,previousDigest:null,transitionId:null,vector:v},pinned),pending:null});
}
export function createRecoveryWitness(i:WitnessIdentity,store:AdmissionPersistence){
 const pinned=identity(i);
 if(typeof store?.transaction!=='function')return fail();
 async function change<T>(work:(r:RecordV1)=>{value:T;next:RecordV1}):Promise<T>{
  let result:{value:T;next:RecordV1}|undefined,called=false,closed=false;
  try{
   await store.transaction(tx=>{
    if(called||closed)return fail();called=true;
    result=work(decode(tx.read(),pinned));
    const raw=JSON.stringify(result.next);decode(raw,pinned);tx.write(raw);
   });
   closed=true;if(!called||!result)return fail();return result.value;
  }catch{return fail();}finally{closed=true;}
 }
 return Object.freeze({
  // Diagnostic only: pending is observable, never a usable head.
  async inspect(){return change(r=>({value:r,next:r}));},
  async compare(expected:WitnessHead,observed:WitnessVector){
   const h=head(expected,pinned),v=vector(observed);
   return change(r=>{
    if(r.pending||!eq(r.head,h)||!eq(r.head.vector,v))return fail();
    return {value:Object.freeze({code:'matched-not-dispatchable' as const,head:r.head}),next:r};
   });
  },
  async prepare(expected:WitnessHead,observed:WitnessVector,successor:WitnessVector,transitionId:string){
   const h=head(expected,pinned),v=vector(observed),n=vector(successor);
   if(!uuid(transitionId)||eq(v,n))return fail();
   return change(r=>{
    if(r.pending||!eq(r.head,h)||!eq(r.head.vector,v))return fail();
    const priorDigest=digest(JSON.stringify(r.head));
    const pending=Object.freeze({priorDigest,successor:next(r.head,{...pinned,sequence:r.head.sequence+1,previousDigest:priorDigest,transitionId,vector:n},pinned)});
    return {value:pending,next:{...r,pending}};
   });
  },
  // Caller must prove actual durable successor and exclusive execution
  // barrier independently. Never infer either from caller-supplied bytes.
  async advance(input:WitnessPending,observed:WitnessVector){
   if(!exact(input,'priorDigest,successor')||!hash(input.priorDigest))return fail();
   const ticket=Object.freeze({priorDigest:input.priorDigest,successor:head(input.successor,pinned)}),v=vector(observed);
   return change(r=>{
    if(!r.pending||!eq(r.pending,ticket)||!eq(r.pending.successor.vector,v))return fail();
    const next=r.pending.successor;
    return {value:Object.freeze({code:'advanced-not-dispatchable' as const,head:next}),next:{...r,head:next,pending:null}};
   });
  }
  // No cancellation, reset, epoch bump, lease release or rebootstrap.
 });
}
