// Source-only, one active scope and bounded retained full evidence.
// All ports must belong to the same current exclusive anchored owner.
import {createHash} from 'node:crypto';
import {createExecutionLedger,initialExecutionLedger,readExecutionLedgerSnapshot,type ExecutionScope,type RecoveryVerifier} from './execution-recovery-ledger.ts';
import {createHostedDispatchGate,initialHostedDispatchGate,hostedScopeDigest,readHostedDispatchGateSnapshot} from './hosted-dispatch-gate.ts';
import {admissionCheckpoint} from './admission-checkpoint.ts';
import {checkedPreparedHead,samePreparedHead} from './prepared-admission-journal.ts';
import {transitionAdmission,type AdmissionState} from './distributed-storage-admission.ts';
import type {HostedOwnedPorts} from './hosted-anchored-persistence.ts';
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
import type {WitnessIdentity} from './monotonic-recovery-witness.ts';
import {createHostedRecoveryRetention} from './hosted-recovery-retention.ts';
const fail=():never=>{throw Error('HOSTED_SCOPE_LIFECYCLE_UNAVAILABLE');};
const hash=(s:string)=>createHash('sha256').update(s,'utf8').digest('hex');
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const int=(x:unknown,min=0):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=min&&x<Number.MAX_SAFE_INTEGER;
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const bounded=(x:unknown):x is string=>typeof x==='string'&&x.length>0&&new TextEncoder().encode(x).byteLength<=32768;
export const HOSTED_IDLE_GATE=JSON.stringify({version:1,idle:true});
type Archive=Readonly<{scopeDigest:string;leaseId:string;fence:number;ledger:string;gate:string;retiredAt:number}>;
type State=Readonly<{version:1;authorityId:string;epoch:number;clock:number;active:string|null;archive:readonly Archive[]}>;
function sealed(ledgerRaw:string,gateRaw:string,id:WitnessIdentity){
 const e=readExecutionLedgerSnapshot(ledgerRaw,id.authorityId,id.epoch),s=e.scope;
 if(!s||!e.barrier?.proofDigest||!e.calls.length||e.calls.some(c=>c.state!=='acknowledged'))return fail();
 const g=readHostedDispatchGateSnapshot(gateRaw,s),last=e.calls.at(-1)!;
 if(g.barrierId!==e.barrier.id||!g.last||g.last.sequence!==last.sequence||g.last.intentDigest!==last.intentDigest||g.last.revision>=e.revision)return fail();
 return {scope:s,scopeDigest:hostedScopeDigest(s)};
}
function decode(raw:unknown,id:WitnessIdentity):State{
 if(!bounded(raw))return fail();
 const s=JSON.parse(raw) as State;
 if(!exact(s,'active,archive,authorityId,clock,epoch,version')||s.version!==1||s.authorityId!==id.authorityId||s.epoch!==id.epoch||
 !uuid(id.authorityId)||!int(id.epoch,1)||!int(s.clock)||!(s.active===null||typeof s.active==='string'&&/^[0-9a-f]{64}$/.test(s.active))||
 !Array.isArray(s.archive)||s.archive.length>32)return fail();
 const scopes=new Set<string>(),leases=new Set<string>(),fences=new Set<number>();
 const archive=s.archive.map(a=>{
  if(!exact(a,'fence,gate,leaseId,ledger,retiredAt,scopeDigest')||!bounded(a.ledger)||!bounded(a.gate)||!int(a.retiredAt)||a.retiredAt>s.clock)return fail();
  const t=sealed(a.ledger,a.gate,id);
  if(a.scopeDigest!==t.scopeDigest||a.leaseId!==t.scope.leaseId||a.fence!==t.scope.fence||
   scopes.has(a.scopeDigest)||leases.has(a.leaseId)||fences.has(a.fence)||a.scopeDigest===s.active)return fail();
  scopes.add(a.scopeDigest);leases.add(a.leaseId);fences.add(a.fence);
  return Object.freeze({scopeDigest:a.scopeDigest,leaseId:a.leaseId,fence:a.fence,ledger:a.ledger,gate:a.gate,retiredAt:a.retiredAt});
 });
 const canonical=Object.freeze({version:1 as const,authorityId:id.authorityId,epoch:id.epoch,clock:s.clock,active:s.active,archive:Object.freeze(archive)});
 if(JSON.stringify(canonical)!==raw)return fail();return canonical;
}
export function initialHostedScopeRegistry(id:WitnessIdentity,now:number){
 const raw=JSON.stringify({version:1,authorityId:id.authorityId,epoch:id.epoch,clock:now,active:null,archive:[]});
 decode(raw,id);return raw;
}
async function read(port:AdmissionPersistence){
 let raw:string|undefined,called=false,closed=false;
 try{
  await port.transaction(tx=>{if(called||closed)return fail();called=true;const v=tx.read();if(!bounded(v))return fail();raw=v;tx.write(v);});
  if(!called||raw===undefined)return fail();return raw;
 }finally{closed=true;}
}
async function replace(port:AdmissionPersistence,expected:string,next:string){
 if(!bounded(next))return fail();let called=false,closed=false;
 try{
  await port.transaction(tx=>{if(called||closed)return fail();called=true;if(tx.read()!==expected)return fail();tx.write(next);});
  if(!called)return fail();
 }finally{closed=true;}
}
export function createHostedScopeLifecycle(identity:WitnessIdentity,owned:HostedOwnedPorts,verify:RecoveryVerifier,clock=Date.now){
 const id=Object.freeze({...identity}),ports=owned.stores;
 if(!uuid(id.authorityId)||!int(id.epoch,1)||typeof verify!=='function'||typeof clock!=='function')return fail();
 const retention=createHostedRecoveryRetention(id,ports.evidence,clock);
 let scope:ExecutionScope|undefined,busy=false,spent=false,failed=false;
 const now=()=>{const n=clock();if(!int(n))return fail();return n;};
 async function admission(){
  const a=await read(ports.admission),j=JSON.parse(await read(ports.journal)),h=admissionCheckpoint(a,id.authorityId);
  if(j.version!==2||j.pending!==null||!samePreparedHead(checkedPreparedHead(j.head,id.authorityId),h))return fail();
  return transitionAdmission((JSON.parse(a) as {state:AdmissionState}).state,{type:'inspect'},now()).state;
 }
 async function registry(){
  const raw=await read(ports.scopes),state=decode(raw,id);
  if(now()<state.clock)return fail();return {raw,state};
 }
 function pin(s:ExecutionScope){
  hostedScopeDigest(s);if(s.authorityId!==id.authorityId||s.epoch!==id.epoch)return fail();return Object.freeze({...s});
 }
 async function guard<T>(work:()=>Promise<T>){
  if(busy||failed)return fail();busy=true;
  try{return await work();}catch{failed=true;return fail();}finally{busy=false;}
 }
 return Object.freeze({
  // Explicit broker ledger resolver, only after an actual active lease.
  provision(input:ExecutionScope){
   const s=pin(input);
   return guard(async()=>{
    if(scope||spent)return fail();
    const {raw,state}=await registry(),d=hostedScopeDigest(s),n=now();
    if(state.active!==null||state.archive.length>=32||state.archive.some(a=>a.leaseId===s.leaseId||a.fence===s.fence||a.scopeDigest===d)||n>=s.expiresAt)return fail();
    const lease=(await admission()).leases.find(l=>l.leaseId===s.leaseId);
    if(!lease||lease.phase!=='active'||!(['fence','principalId','sessionId','kind','expiresAt'] as const).every(k=>lease[k]===s[k]))return fail();
    const e=readExecutionLedgerSnapshot(await read(ports.execution),id.authorityId,id.epoch);
    if(e.scope!==null||e.revision!==0||await read(ports.dispatch)!==HOSTED_IDLE_GATE)return fail();
    if(new TextEncoder().encode(raw).byteLength>8192)return fail();
    await retention.assertCapacity();
    const next=JSON.stringify({...state,clock:n,active:d});decode(next,id);
    await replace(ports.scopes,raw,next);
    await replace(ports.dispatch,HOSTED_IDLE_GATE,initialHostedDispatchGate(s,n));
    scope=s;spent=true;
    return createExecutionLedger(id.authorityId,id.epoch,ports.execution,clock,verify);
   });
  },
  gateFor(input:ExecutionScope){
   const s=pin(input);
   return guard(async()=>{
    if(!scope||hostedScopeDigest(s)!==hostedScopeDigest(scope))return fail();
    const {state}=await registry();
    if(state.active!==hostedScopeDigest(s))return fail();
    readHostedDispatchGateSnapshot(await read(ports.dispatch),s);
    return createHostedDispatchGate(s,ports.dispatch,clock);
   });
  },
  // Host must call after independent authority settlement returned released.
  // No retirement of unknown, unfinished or quarantined work.
  retire(){
   return guard(async()=>{
    if(!scope)return fail();
    const s=scope,d=hostedScopeDigest(s),{raw,state}=await registry();
    if(state.active!==d)return fail();
    const a=await admission();
    if(a.leases.some(l=>l.leaseId===s.leaseId||l.fence===s.fence)||a.nextFence<=s.fence)return fail();
    const ledger=await read(ports.execution),gate=await read(ports.dispatch),t=sealed(ledger,gate,id);
    if(t.scopeDigest!==d)return fail();
    const proof=readExecutionLedgerSnapshot(ledger,id.authorityId,id.epoch).barrier?.proofDigest;
    if(!proof)return fail();
    // The runtime calls retire only after the actual authority release ack.
    // This records that acknowledgment, not a new release permission.
    await retention.recordRelease(s,proof,hash(ledger));
    const n=now(),archived={scopeDigest:d,leaseId:s.leaseId,fence:s.fence,ledger,gate,retiredAt:n};
    // Archive complete evidence first. Interrupted steps retain ownership
    // and cannot be automatically resumed or used to open another scope.
    const next=JSON.stringify({...state,clock:n,active:null,archive:[...state.archive,archived]});
    decode(next,id);
    await replace(ports.scopes,raw,next);
    await replace(ports.execution,ledger,initialExecutionLedger(id.authorityId,id.epoch,n));
    await replace(ports.dispatch,gate,HOSTED_IDLE_GATE);
    scope=undefined;
    return Object.freeze({scopeDigest:d,ledgerDigest:hash(ledger),gateDigest:hash(gate)});
   });
  }
 });
}
