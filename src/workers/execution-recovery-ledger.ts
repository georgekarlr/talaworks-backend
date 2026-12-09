// Unregistered bounded execution ledger candidate. All inputs are internal,
// server-constructed references, never public request fields. One slot and
// sequential calls are deliberate prototype constraints, not a traffic budget.
// No dispatch, release, reset, epoch migration, or hosted wiring exists here.
import {createHash} from 'node:crypto';
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
import type {AdmissionKind} from './distributed-storage-admission.ts';
import {storageRoute} from './storage-routes.ts';

export type ExecutionScope=Readonly<{authorityId:string;epoch:number;leaseId:string;fence:number;principalId:string;sessionId:string;kind:AdmissionKind;method:string|null;path:string|null;manifestDigest:string;intentDigest:string;expiresAt:number}>;
type Call=Readonly<{sequence:number;intentDigest:string;state:'outstanding'|'acknowledged'|'unknown';resultDigest:string|null}>;
type Barrier=Readonly<{id:string;proofDigest:string|null}>;
export type ExecutionLedger=Readonly<{version:1;authorityId:string;epoch:number;revision:number;clock:number;scope:ExecutionScope|null;calls:readonly Call[];barrier:Barrier|null}>;
type Command=
 | {type:'register';scope:ExecutionScope}
 | {type:'start';scope:ExecutionScope;sequence:number;intentDigest:string}
 | {type:'observe';scope:ExecutionScope;sequence:number;intentDigest:string;outcome:'acknowledged'|'unknown';resultDigest:string|null}
 | {type:'freeze';scope:ExecutionScope;barrierId:string};
export type RecoveryObservation=Readonly<{authorityId:string;epoch:number;barrierId:string;snapshotDigest:string;proofDigest:string}>;
export type RecoveryVerifier=(snapshot:ExecutionLedger,snapshotDigest:string)=>Promise<RecoveryObservation>;
export type SealedExecutionEvidence=Readonly<{scope:ExecutionScope;barrierId:string;revision:number;snapshotDigest:string;proofDigest:string}>;
const fail=():never=>{throw Error('EXECUTION_LEDGER_UNAVAILABLE');};
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
const int=(x:unknown,min=0,max=Number.MAX_SAFE_INTEGER-1):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<=max;
const exact=(x:unknown,keys:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===keys;
const digest=(raw:string)=>createHash('sha256').update(raw,'utf8').digest('hex');
const maxCalls=64,maxBytes=32768;
function scope(s:ExecutionScope,id:string,epoch:number):ExecutionScope{
 if(!exact(s,'authorityId,epoch,expiresAt,fence,intentDigest,kind,leaseId,manifestDigest,method,path,principalId,sessionId')||s.authorityId!==id||s.epoch!==epoch||!uuid(s.leaseId)||!uuid(s.principalId)||!uuid(s.sessionId)||!int(s.fence,1)||!int(s.expiresAt,1)||!hash(s.manifestDigest)||!hash(s.intentDigest))return fail();
 if(s.kind==='cleanup'){
  if(s.method!==null||s.path!==null)return fail();
 }else{
  if(!['read','write'].includes(s.kind)||typeof s.path!=='string'||s.path.length>512||typeof s.method!=='string')return fail();
  const route=storageRoute(s.path);
  if(!route||route.admission!==s.kind||!route.methods.includes(s.method))return fail();
 }
 return Object.freeze({authorityId:s.authorityId,epoch:s.epoch,leaseId:s.leaseId,fence:s.fence,principalId:s.principalId,sessionId:s.sessionId,kind:s.kind,method:s.method,path:s.path,manifestDigest:s.manifestDigest,intentDigest:s.intentDigest,expiresAt:s.expiresAt});
}
function checked(s:ExecutionLedger,id:string,epoch:number):ExecutionLedger{
 if(!uuid(id)||!int(epoch,1)||!exact(s,'authorityId,barrier,calls,clock,epoch,revision,scope,version')||s.version!==1||s.authorityId!==id||s.epoch!==epoch||!int(s.revision)||!int(s.clock)||!Array.isArray(s.calls)||s.calls.length>maxCalls)return fail();
 const ref=s.scope===null?null:scope(s.scope,id,epoch);
 if(!ref&&(s.calls.length||s.barrier!==null||s.revision!==0))return fail();
 const calls=s.calls.map((c,i)=>{
  if(!exact(c,'intentDigest,resultDigest,sequence,state')||c.sequence!==i+1||!hash(c.intentDigest)||!['outstanding','acknowledged','unknown'].includes(c.state)||((c.state==='acknowledged')?!hash(c.resultDigest):c.resultDigest!==null)||c.state!=='acknowledged'&&i!==s.calls.length-1)return fail();
  return Object.freeze({sequence:c.sequence,intentDigest:c.intentDigest,state:c.state,resultDigest:c.resultDigest});
 });
 let barrier:Barrier|null=null;
 if(s.barrier!==null){
  if(!exact(s.barrier,'id,proofDigest')||!uuid(s.barrier.id)||!(s.barrier.proofDigest===null||hash(s.barrier.proofDigest)))return fail();
  barrier=Object.freeze({id:s.barrier.id,proofDigest:s.barrier.proofDigest});
 }
 return Object.freeze({version:1,authorityId:id,epoch,revision:s.revision,clock:s.clock,scope:ref,calls:Object.freeze(calls),barrier});
}
function encode(s:ExecutionLedger){
 const raw=JSON.stringify(s);if(new TextEncoder().encode(raw).length>maxBytes)return fail();return raw;
}
function decode(raw:unknown,id:string,epoch:number){
 if(typeof raw!=='string'||raw.length>maxBytes||new TextEncoder().encode(raw).length>maxBytes)return fail();
 const s=checked(JSON.parse(raw),id,epoch);
 // Reject noncanonical records, including duplicate JSON keys.
 if(encode(s)!==raw)return fail();return s;
}
// Read-only validation for the unregistered checkpoint composition.
// No storage write, clock advancement, lease grant or recovery authority.
export function readExecutionLedgerSnapshot(raw:unknown,authorityId:string,epoch:number):ExecutionLedger{
 return decode(raw,authorityId,epoch);
}
export function initialExecutionLedger(authorityId:string,epoch:number,now:number){
 return encode(checked({version:1,authorityId,epoch,revision:0,clock:now,scope:null,calls:[],barrier:null},authorityId,epoch));
}
function pin(c:Command,id:string,epoch:number):Command{
 const ref=scope(c?.scope,id,epoch);
 switch(c.type){
  case 'register':
   if(!exact(c,'scope,type'))return fail();return {type:c.type,scope:ref};
  case 'start':
   if(!exact(c,'intentDigest,scope,sequence,type')||!int(c.sequence,1,maxCalls)||!hash(c.intentDigest))return fail();
   return {...c,scope:ref};
  case 'observe':
   if(!exact(c,'intentDigest,outcome,resultDigest,scope,sequence,type')||!int(c.sequence,1,maxCalls)||!hash(c.intentDigest)||!['acknowledged','unknown'].includes(c.outcome)||(c.outcome==='acknowledged'?!hash(c.resultDigest):c.resultDigest!==null))return fail();
   return {...c,scope:ref};
  case 'freeze':
   if(!exact(c,'barrierId,scope,type')||!uuid(c.barrierId))return fail();return {...c,scope:ref};
  default:return fail();
 }
}
function transition(s:ExecutionLedger,c:Command,now:number):ExecutionLedger{
 if(!int(now,s.clock)||s.revision>=Number.MAX_SAFE_INTEGER-2)return fail();
 const next=(patch:Partial<ExecutionLedger>)=>checked({...s,...patch,clock:now,revision:s.revision+1},s.authorityId,s.epoch);
 if(c.type==='register'){
  if(s.scope||s.barrier||now>=c.scope.expiresAt)return fail();
  return next({scope:c.scope});
 }
 if(!s.scope||JSON.stringify(s.scope)!==JSON.stringify(c.scope))return fail();
 const last=s.calls.at(-1);
 switch(c.type){
  case 'start':
   if(s.barrier||now>=s.scope.expiresAt||s.calls.length>=maxCalls||c.sequence!==s.calls.length+1||last&&last.state!=='acknowledged')return fail();
   return next({calls:[...s.calls,{sequence:c.sequence,intentDigest:c.intentDigest,state:'outstanding',resultDigest:null}]});
  case 'observe':
   if(!last||last.state!=='outstanding'||last.sequence!==c.sequence||last.intentDigest!==c.intentDigest)return fail();
   // Late observations are allowed but invalidate any staged proof. An
   // acknowledgment is just a recorded fact, never execution cessation.
   return next({calls:[...s.calls.slice(0,-1),{...last,state:c.outcome,resultDigest:c.resultDigest}],barrier:s.barrier&&{...s.barrier,proofDigest:null}});
  case 'freeze':
   if(s.barrier)return fail();
   return next({barrier:{id:c.barrierId,proofDigest:null}});
  default:return fail();
 }
}
// Store must be dedicated, atomic and durable; a successful transaction
// acknowledges exactly one committed record. Clock is trusted and monotonic.
// The caller must separately prove the admission lease is active and pin the
// witness epoch; this port does not itself consult the admission authority.
export function createExecutionLedger(id:string,epoch:number,store:AdmissionPersistence,clock:()=>number,verify:RecoveryVerifier){
 if(!uuid(id)||!int(epoch,1)||typeof store?.transaction!=='function'||typeof clock!=='function'||typeof verify!=='function')return fail();
 async function change(work:(s:ExecutionLedger,raw:string)=>ExecutionLedger){
  try{
   let result:ExecutionLedger|undefined,called=false,closed=false;
   await store.transaction(tx=>{
    if(called||closed)return fail();called=true;
    const s=decode(tx.read(),id,epoch);const raw=encode(s);
    result=checked(work(s,raw),id,epoch);tx.write(encode(result));
   });
   closed=true;if(!called||!result)return fail();return result;
  }catch{return fail();}
 }
 return Object.freeze({
  async apply(command:Command){
   const c=pin(command,id,epoch);
   return change(s=>transition(s,c,clock()));
  },
  async inspect(){return change(s=>s);},
  // Strict subset of certified snapshots. A frozen ledger with all calls
  // acknowledged has no remaining valid mutating transition: no starts,
  // late observations, re-registration, refreeze, or recertification.
  // This is structural immutability under the trusted port, NOT a proof
  // against restore/tampering, external execution, or epoch changes.
  async readSealed():Promise<SealedExecutionEvidence>{
   const s=await change(s=>{
    if(!s.scope||!s.barrier?.proofDigest||s.calls.length===0||s.calls.some(c=>c.state!=='acknowledged'))return fail();
    return s;
   });
   return Object.freeze({scope:s.scope!,barrierId:s.barrier!.id,revision:s.revision,snapshotDigest:digest(encode(s)),proofDigest:s.barrier!.proofDigest!});
  },
  async certify(barrierId:string){
   if(!uuid(barrierId))return fail();
   const before=await change(s=>{
    if(s.barrier?.id!==barrierId||s.barrier.proofDigest!==null)return fail();return s;
   });
   const head=digest(encode(before));
   // Trusted verifier must independently prove cessation and canonical
   // outcome. A digest, HTTP status or local ledger alone is insufficient.
   const p=await verify(before,head);
   if(!exact(p,'authorityId,barrierId,epoch,proofDigest,snapshotDigest')||p.authorityId!==id||p.epoch!==epoch||p.barrierId!==barrierId||p.snapshotDigest!==head||!hash(p.proofDigest))return fail();
   const proofDigest=p.proofDigest;
   return change((s,raw)=>{
    if(digest(raw)!==head||s.barrier?.id!==barrierId||s.barrier.proofDigest!==null)return fail();
    const now=clock();if(!int(now,s.clock)||s.revision>=Number.MAX_SAFE_INTEGER-2)return fail();
    return {...s,revision:s.revision+1,clock:now,barrier:{id:barrierId,proofDigest}};
   });
  }
  // Deliberately no unfreeze/release/recycle method. A later composed
  // protocol must hold the barrier through separately durable release.
 });
}
