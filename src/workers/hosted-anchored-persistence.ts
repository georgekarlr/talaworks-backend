// Owner-scoped seven-domain checkpoint composition. The existing witness
// schema is retained: executionDigest binds both execution, dispatch, cleanup job, scope archive and recovery evidence
// records, using a domain-separated digest envelope. Fresh genesis only.
import {createHash,randomUUID} from 'node:crypto';
import type {AdmissionPersistence,AdmissionTransaction} from './distributed-admission-authority.ts';
import {createRecoveryWitness,recoveryWitnessVector,witnessHeadDigest,type WitnessIdentity} from './monotonic-recovery-witness.ts';
import {createRecoveryAnchor,createAnchoredRecoveryWitness} from './recovery-witness-anchor.ts';
import {createHostedExclusiveOwner} from './hosted-exclusive-owner.ts';
import {admissionCheckpoint} from './admission-checkpoint.ts';
import {readExecutionLedgerSnapshot,type ExecutionScope} from './execution-recovery-ledger.ts';
import {checkedPreparedHead,samePreparedHead} from './prepared-admission-journal.ts';
import {transitionAdmission,type AdmissionState,type AdmissionLease} from './distributed-storage-admission.ts';
import {hostedScopeDigest} from './hosted-dispatch-gate.ts';
import type {HostedFenceCoordinator} from './hosted-fenced-transport.ts';
import type {HostedDispatchCall,HostedOutboundRequest} from './hosted-execution-broker.ts';
const fail=():never=>{throw Error('HOSTED_ANCHORED_PERSISTENCE_UNAVAILABLE');};
const domains=['admission','journal','execution','dispatch','jobs','scopes','evidence'] as const;
type Domain=typeof domains[number];
type Bytes=Readonly<Record<Domain,string>>;
type Stores=Readonly<Record<Domain|'owner'|'witness'|'anchor',AdmissionPersistence>>;
const eq=(a:unknown,b:unknown)=>JSON.stringify(a)===JSON.stringify(b);
const bounded=(x:unknown):x is string=>typeof x==='string'&&x.length>0&&x.length<=32768&&new TextEncoder().encode(x).length<=32768;
const hash=(x:string)=>createHash('sha256').update(x,'utf8').digest('hex');
export function hostedCheckpointVector(raw:Bytes){
 if(!raw||Object.keys(raw).sort().join(',')!=='admission,dispatch,evidence,execution,jobs,journal,scopes'||domains.some(k=>!bounded(raw[k])))return fail();
 return recoveryWitnessVector({admission:raw.admission,journal:raw.journal,
  execution:JSON.stringify(['tw-hosted-execution-dispatch-jobs-scopes-evidence-v1',hash(raw.execution),hash(raw.dispatch),hash(raw.jobs),hash(raw.scopes),hash(raw.evidence)])});
}
async function access(store:AdmissionPersistence,expected?:string,next?:string){
 let value:string|undefined,called=false,closed=false;
 try{
  await store.transaction(tx=>{
   if(called||closed)return fail();called=true;
   const raw=tx.read();if(!bounded(raw)||expected!==undefined&&raw!==expected)return fail();
   value=raw;tx.write(next??raw);
  });
  if(!called||value===undefined)return fail();return value;
 }finally{closed=true;}
}
type Authorize= (call:HostedDispatchCall,request:HostedOutboundRequest,signal:AbortSignal)=>Promise<true>;
export type HostedOwnedPorts=Readonly<{
 stores:Readonly<Record<Domain,AdmissionPersistence>>;
 witness:()=>Promise<WitnessIdentity>;
 coordinator:HostedFenceCoordinator;
}>;
// The host must exclusively own every raw port, including restore controls.
// The owner and anchor must be independently rollback-protected; this code
// cannot establish that from distinct object identities. No raw port may
// be used by any other operational component or legacy deployment.
// One active scope at a time; explicit owner-scoped provisioning and retirement.
export function createHostedAnchoredPersistence(input:WitnessIdentity,stores:Stores,authorize:Authorize,clock=Date.now){
 if(!stores||Object.keys(stores).sort().join(',')!=='admission,anchor,dispatch,evidence,execution,jobs,journal,owner,scopes,witness'||
 Object.values(stores).some(p=>typeof p?.transaction!=='function')||new Set(Object.values(stores)).size!==10||
 typeof authorize!=='function'||typeof clock!=='function')return fail();
 const id=Object.freeze({authorityId:input.authorityId,epoch:input.epoch}),raw=Object.freeze({...stores});
 const owner=createHostedExclusiveOwner(id,raw.owner);
 const witness=createAnchoredRecoveryWitness(id,createRecoveryWitness(id,raw.witness),createRecoveryAnchor(id,raw.anchor));
 let busy=false,failed=false;
 async function read():Promise<Bytes>{
  const admission=await access(raw.admission),journal=await access(raw.journal),execution=await access(raw.execution),dispatch=await access(raw.dispatch),jobs=await access(raw.jobs),scopes=await access(raw.scopes),evidence=await access(raw.evidence);
  return Object.freeze({admission,journal,execution,dispatch,jobs,scopes,evidence});
 }
 return Object.freeze({
  async run<T>(work:(ports:HostedOwnedPorts)=>Promise<T>):Promise<T>{
   if(busy||failed||typeof work!=='function')return fail();busy=true;
   let open=false,poisoned=false,transactionActive=false,coordinating=false,dispatchWrite=false;
   try{
    const ticket=await owner.acquire();open=true;
    const assert=async()=>{if(!open||poisoned)return fail();await owner.assert(ticket);if(!open||poisoned)return fail();};
    async function matched(){
     await assert();
     const state=await witness.inspect();if(state.pending)return fail();
     const bytes=await read(),vector=hostedCheckpointVector(bytes);
     const m=await witness.compare(state.head,vector);
     if(m.code!=='matched-not-dispatchable'||!eq(m.head,state.head))return fail();
     await assert();return {bytes,vector,head:state.head};
    }
    function persistence(domain:Domain):AdmissionPersistence{
     return Object.freeze({async transaction(work:(tx:AdmissionTransaction)=>void){
      if(!open||poisoned||transactionActive){poisoned=true;return fail();}
      transactionActive=true;
      try{
       const old=await matched();let proposal:string|undefined,readOnce=false,callbackOpen=true;
       const tx:AdmissionTransaction=Object.freeze({
        read(){if(!callbackOpen||readOnce)return fail();readOnce=true;return old.bytes[domain];},
        write(next){if(!callbackOpen||!readOnce||proposal!==undefined||!bounded(next))return fail();proposal=next;}
       });
       try{if(work(tx)!==undefined||!readOnce||proposal===undefined)return fail();}finally{callbackOpen=false;}
       if(proposal===old.bytes[domain])return;
       if(coordinating&&(!dispatchWrite||domain!=='dispatch'))return fail();
       const next=Object.freeze({...old.bytes,[domain]:proposal}),vector=hostedCheckpointVector(next);
       const pending=await witness.prepare(old.head,old.vector,vector,randomUUID());
       if(pending.priorDigest!==witnessHeadDigest(old.head,id)||!eq(pending.successor.vector,vector))return fail();
       await assert();if(!eq(await read(),old.bytes))return fail();
       const prepared=await witness.inspect();if(!eq(prepared.pending,pending)||!eq(prepared.head,old.head))return fail();
       await access(raw[domain],old.bytes[domain],proposal);
       const observed=await read();if(!eq(observed,next))return fail();
       await assert();
       const advanced=await witness.advance(pending,hostedCheckpointVector(observed));
       if(!eq(advanced.head,pending.successor))return fail();
       await matched();
      }catch{poisoned=true;return fail();}finally{transactionActive=false;}
     }});
    }
    function verifyScope(bytes:Bytes,scope:ExecutionScope,call?:HostedDispatchCall){
     const scopeDigest=hostedScopeDigest(scope);
     if(scope.authorityId!==id.authorityId||scope.epoch!==id.epoch)return fail();
     const ledger=readExecutionLedgerSnapshot(bytes.execution,id.authorityId,id.epoch);
     if(!ledger.scope||hostedScopeDigest(ledger.scope)!==scopeDigest)return fail();
     const gate=JSON.parse(bytes.dispatch);
     if(gate?.scopeDigest!==scopeDigest||gate.version!==1||gate.barrierId!==null)return fail();
     const head=admissionCheckpoint(bytes.admission,id.authorityId),a=JSON.parse(bytes.admission) as {state:AdmissionState};
     const journal=JSON.parse(bytes.journal);
     if(journal?.version!==2||journal.pending!==null||!samePreparedHead(checkedPreparedHead(journal.head,id.authorityId),head))return fail();
     const now=clock(),validated=transitionAdmission(a.state,{type:'inspect'},now);
     const lease:AdmissionLease|undefined=validated.state.leases.find(l=>l.leaseId===scope.leaseId);
     if(!lease||!(['fence','principalId','sessionId','kind','expiresAt'] as const).every(k=>lease[k]===scope[k]))return fail();
     if(call){
      const last=ledger.calls.at(-1);
      if(lease.phase!=='active'||now>=scope.expiresAt||ledger.barrier||ledger.revision!==call.revision||
       !last||last.state!=='outstanding'||last.sequence!==call.sequence||last.intentDigest!==call.intentDigest||
       call.sequence!==(gate.last?.sequence??0)+1)return fail();
     }
    }
    const coordinator:HostedFenceCoordinator=Object.freeze({
     async dispatch(call,request,signal,action){
      if(!open||poisoned||coordinating||transactionActive||signal.aborted)return fail();
      coordinating=true;
      try{
       const before=await matched();verifyScope(before.bytes,call.scope,call);
       if(await authorize(call,request,signal)!==true||signal.aborted)return fail();
       const again=await matched();if(!eq(again.bytes,before.bytes))return fail();
       verifyScope(again.bytes,call.scope,call);
       // Owner remains held across the durable claim and actual dispatch.
       dispatchWrite=true;
       const value=await action();dispatchWrite=false;
       const after=await matched(),g=JSON.parse(after.bytes.dispatch);
       if(g.barrierId!==null||g.last?.sequence!==call.sequence||g.last?.revision!==call.revision||
          g.last?.intentDigest!==call.intentDigest||domains.some(k=>k!=='dispatch'&&after.bytes[k]!==before.bytes[k]))return fail();
       return value;
      }catch{poisoned=true;return fail();}finally{dispatchWrite=false;coordinating=false;}
     },
     async close(scope,action){
      if(!open||poisoned||coordinating||transactionActive)return fail();
      coordinating=true;
      try{
       const before=await matched();verifyScope(before.bytes,scope);
       dispatchWrite=true;
       const value=await action();dispatchWrite=false;
       const after=await matched(),g=JSON.parse(after.bytes.dispatch);
       if(typeof g.barrierId!=='string'||!g.barrierId||domains.some(k=>k!=='dispatch'&&after.bytes[k]!==before.bytes[k]))return fail();
       return value;
      }catch{poisoned=true;return fail();}finally{dispatchWrite=false;coordinating=false;}
     }
    });
    const ports=Object.freeze({admission:persistence('admission'),journal:persistence('journal'),
     execution:persistence('execution'),dispatch:persistence('dispatch'),jobs:persistence('jobs'),scopes:persistence('scopes'),evidence:persistence('evidence')});
    await matched();
    const result=await work(Object.freeze({stores:ports,witness:async()=>{
     if(transactionActive||coordinating)return fail();await matched();return id;
    },coordinator}));
    if(poisoned||transactionActive||coordinating)return fail();
    await matched();open=false;await owner.release(ticket);return result;
   }catch{
    // Retain owner on any uncertain acknowledgment or failed callback.
    // No automatic recovery, expiry or replay. Operator evidence required.
    failed=true;return fail();
   }finally{open=false;busy=false;}
  }
 });
}
