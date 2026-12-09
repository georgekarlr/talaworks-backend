// Synthetic, offline checkpoint planner. Only supports one exact active
// storage lease with registered execution scope, and its quarantine+freeze
// successor. Does not read live stores, commit, dispatch, release, or prove
// external cessation. The caller must independently ensure exclusive access
// to all three records while collecting and applying a prepared successor.
import {admissionCheckpoint} from './admission-checkpoint.ts';
import {checkedPreparedHead,samePreparedHead,createPreparedCheckpointJournal} from './prepared-admission-journal.ts';
import {createAdmissionAuthority,type AdmissionPersistence} from './distributed-admission-authority.ts';
import {preparedAdmissionPersistence} from './prepared-admission-persistence.ts';
import {transitionAdmission,newAdmissionState,type AdmissionPolicy,type AdmissionState,type AdmissionLease} from './distributed-storage-admission.ts';
import {createExecutionLedger,readExecutionLedgerSnapshot} from './execution-recovery-ledger.ts';
import {recoveryWitnessVector,type WitnessIdentity} from './monotonic-recovery-witness.ts';
export type RecoveryCheckpointBytes=Readonly<{admission:string;journal:string;execution:string}>;
type Config=Readonly<{authorityId:string;epoch:number;policy:AdmissionPolicy}>;
const fail=():never=>{throw Error('SYNTHETIC_CHECKPOINT_UNAVAILABLE');};
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
const eq=(a:unknown,b:unknown)=>JSON.stringify(a)===JSON.stringify(b);
function config(c:Config):Config{
 if(!exact(c,'authorityId,epoch,policy')||!uuid(c.authorityId)||!Number.isSafeInteger(c.epoch)||c.epoch<1||c.epoch>=Number.MAX_SAFE_INTEGER)return fail();
 return Object.freeze({authorityId:c.authorityId,epoch:c.epoch,policy:newAdmissionState(c.policy,0).policy});
}
function canonical(raw:string){
 const value=JSON.parse(raw);if(JSON.stringify(value)!==raw)return fail();return value;
}
export function inspectSyntheticCheckpoint(input:Config,bytes:RecoveryCheckpointBytes){
 const c=config(input),vector=recoveryWitnessVector(bytes);
 const a=canonical(bytes.admission) as {version:number;authorityId:string;revision:number;state:AdmissionState};
 const h=admissionCheckpoint(bytes.admission,c.authorityId);
 if(h.revision>=Number.MAX_SAFE_INTEGER||!eq(a.state?.policy,c.policy))return fail();
 const validated=transitionAdmission(a.state,{type:'inspect'},a.state.clock);
 if(!eq(validated.state,a.state)||a.state.leases.length!==1)return fail();
 const l:AdmissionLease=validated.state.leases[0];
 const j=canonical(bytes.journal);
 if(!exact(j,'head,pending,sequence,version')||j.version!==2||j.pending!==null||!Number.isSafeInteger(j.sequence)||j.sequence<h.revision||j.sequence>=Number.MAX_SAFE_INTEGER||!samePreparedHead(checkedPreparedHead(j.head,c.authorityId),h))return fail();
 const e=readExecutionLedgerSnapshot(bytes.execution,c.authorityId,c.epoch),s=e.scope;
 if(!s||s.kind==='cleanup'||!(['leaseId','principalId','sessionId','kind','fence','expiresAt'] as const).every(k=>s[k]===l[k]))return fail();
 if(e.clock>a.state.clock&&l.phase==='active'&&e.clock>=l.expiresAt)return fail();
 if(l.phase==='active'&&e.barrier===null)return Object.freeze({phase:'active' as const,lease:l,ledger:e,vector,admissionRevision:h.revision,journalSequence:j.sequence as number});
 if(l.phase==='quarantined'&&e.barrier!==null)return Object.freeze({phase:'quarantined-frozen' as const,lease:l,ledger:e,vector,admissionRevision:h.revision,journalSequence:j.sequence as number});
 return fail();
}
function cell(seed:string){
 let raw=seed;
 const store:AdmissionPersistence={async transaction(work){
  let next:string|undefined,read=false;
  work({read(){if(read)return fail();read=true;return raw;},write(v){if(!read||next!==undefined)return fail();next=v;}});
  if(!read||next===undefined)return fail();raw=next;
 }};
 return {store,raw:()=>raw};
}
// Compute a deterministic successor in private scratch stores only.
// Use the actual prepared authority and execution ledger, not an invented
// digest or a caller-selected arbitrary next state.
export async function planSyntheticQuarantine(input:Config,bytes:RecoveryCheckpointBytes,transitionId:string,barrierId:string,now:number){
 const c=config(input),old=Object.freeze({...bytes});
 const before=inspectSyntheticCheckpoint(c,old);
 if(before.phase!=='active'||!uuid(transitionId)||!uuid(barrierId)||!Number.isSafeInteger(now)||now<before.ledger.clock)return fail();
 const a=cell(old.admission),j=cell(old.journal),e=cell(old.execution);
 const journal=createPreparedCheckpointJournal(c.authorityId,j.store,async()=>fail(),()=>transitionId);
 const authority=createAdmissionAuthority({authorityId:c.authorityId,policy:c.policy},preparedAdmissionPersistence(c.authorityId,a.store,journal.journal),()=>now,async()=>false);
 const ledger=createExecutionLedger(c.authorityId,c.epoch,e.store,()=>now,async()=>fail());
 const {leaseId,fence,principalId,sessionId,kind}=before.lease;
 const changed=await authority.apply({type:'uncertain',leaseId,fence,principalId,sessionId,kind});
 if(changed.code!=='quarantined')return fail();
 await ledger.apply({type:'freeze',scope:before.ledger.scope!,barrierId});
 const successor=Object.freeze({admission:a.raw(),journal:j.raw(),execution:e.raw()});
 const after=inspectSyntheticCheckpoint(c,successor);
 if(after.phase!=='quarantined-frozen'||after.admissionRevision!==before.admissionRevision+1||after.journalSequence!==before.journalSequence+1||after.ledger.revision!==before.ledger.revision+1||after.ledger.barrier?.id!==barrierId||after.ledger.barrier.proofDigest!==null||!eq(after.ledger.calls,before.ledger.calls))return fail();
 return Object.freeze({code:'planned-not-dispatchable' as const,transitionId,before:before.vector,after:after.vector,successor});
}
