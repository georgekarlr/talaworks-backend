// CI-only composed synthetic broker, admission and prepared journal.
// No real provider, reusable dispatch grant, or production binding.
// Explicit reconciliation below is synthetic-only.
import {DurableObject} from 'cloudflare:workers';
import {durableAdmissionPersistence,type AdmissionObjectStorage} from '../../src/workers/durable-admission-persistence.ts';
import {createAdmissionAuthority,initialAdmissionRecord} from '../../src/workers/distributed-admission-authority.ts';
import {createPreparedCheckpointJournal,initialPreparedJournal,type PreparedJournal} from '../../src/workers/prepared-admission-journal.ts';
import {admissionCheckpoint} from '../../src/workers/admission-checkpoint.ts';
import {preparedAdmissionPersistence} from '../../src/workers/prepared-admission-persistence.ts';
import {createExecutionLedger,initialExecutionLedger,type ExecutionScope,type RecoveryObservation,type SealedExecutionEvidence} from '../../src/workers/execution-recovery-ledger.ts';
import {createExecutionAuthorization} from '../../src/workers/execution-authorization.ts';
import {createSyntheticExecutionBroker} from '../../src/workers/synthetic-execution-broker.ts';
import {createSyntheticRecoveryVerifier} from '../../src/workers/synthetic-recovery-verifier.ts';
import type {SettlementVerifier} from '../../src/workers/distributed-admission-authority.ts';
import type {AdmissionLease} from '../../src/workers/distributed-storage-admission.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const config={authorityId:uid(100),policy:{storageLimit:1,cleanupLimit:1,leaseMs:1000}},identity={authorityId:config.authorityId,epoch:3},h='a'.repeat(64),j='b'.repeat(64),barrierId=uid(9);
const groups=['normal','entry','effect','lost','unknown','freeze-lost','quarantine','missing'];
const actor={principalId:uid(2),sessionId:uid(3)},ref={...actor,leaseId:uid(1),kind:'write' as const,fence:1};
const scope:ExecutionScope={...ref,...identity,expiresAt:1100,method:'POST',path:'/api/v1/data-submissions/'+uid(4)+'/attachment-reservations/'+uid(5)+'/transfer',manifestDigest:h,intentDigest:j};
const fail=():never=>{throw Error('FIXTURE_BROKER_UNAVAILABLE');};
type JournalStub=PreparedJournal&{provision:()=>Promise<void>;status:()=>Promise<unknown>};
type AdmissionStub={provision:()=>Promise<void>;activate:(group:string)=>Promise<unknown>;observeActive:(group:string,lease:AdmissionLease)=>Promise<AdmissionLease>;quarantine:(group:string)=>Promise<unknown>;inspect:(group:string)=>Promise<unknown>;reconcile:(group:string,variant:string)=>Promise<unknown>;reuse:(group:string)=>Promise<unknown>};
type BrokerStub={provision:()=>Promise<void>;exercise:(group:string,action:string)=>Promise<unknown>;readSealed:(group:string)=>Promise<SealedExecutionEvidence>};
type Env={JOURNAL:{getByName:(n:string)=>JournalStub};ADMISSION:{getByName:(n:string)=>AdmissionStub};BROKER:{getByName:(n:string)=>BrokerStub};SYNTHETIC:{fetch:(r:Request)=>Promise<Response>}};
function storage(ctx:{storage:unknown}){return ctx.storage as AdmissionObjectStorage;}
async function seed(s:AdmissionObjectStorage,raw:string){
 s.transactionSync(()=>{s.sql.exec('CREATE TABLE IF NOT EXISTS admission (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL)');s.sql.exec('INSERT INTO admission VALUES(1,?)',raw);});await s.sync();
}
const initial=initialAdmissionRecord(config,100);
export class BrokerJournalFixture extends DurableObject<Env>{
 async provision(){await seed(storage(this.ctx),initialPreparedJournal(admissionCheckpoint(initial,config.authorityId)));}
 private journal(){return createPreparedCheckpointJournal(config.authorityId,durableAdmissionPersistence(storage(this.ctx)),async()=>fail()).journal;}
 claim(...args:Parameters<PreparedJournal['claim']>){return this.journal().claim(...args);}
 prepare(...args:Parameters<PreparedJournal['prepare']>){return this.journal().prepare(...args);}
 advance(...args:Parameters<PreparedJournal['advance']>){return this.journal().advance(...args);}
 async status(){const rows=storage(this.ctx).sql.exec('SELECT value FROM admission WHERE id=1').toArray();if(rows.length!==1)return fail();const r=JSON.parse(String(rows[0].value));return {revision:r.head.revision,pending:r.pending!==null};}
}
export class BrokerAdmissionFixture extends DurableObject<Env>{
 async provision(){await seed(storage(this.ctx),initial);}
 private recovering=false;
 private authority(group:string,verify:SettlementVerifier=async()=>false,loseAdvance=()=>false){
  if(!groups.includes(group))return fail();
  // Fresh private stub for each command.
  const journal:PreparedJournal={claim:id=>this.env.JOURNAL.getByName(group).claim(id),prepare:(t,n)=>this.env.JOURNAL.getByName(group).prepare(t,n),advance:async(t,n)=>{
   const result=await this.env.JOURNAL.getByName(group).advance(t,n);
   if(loseAdvance())return fail();return result;
  }};
  return createAdmissionAuthority(config,preparedAdmissionPersistence(config.authorityId,durableAdmissionPersistence(storage(this.ctx)),journal),()=>100,verify);
 }
 async activate(group:string){
  const a=this.authority(group),{fence,...r}=ref;
  const reserved=await a.apply({type:'acquire',...r});
  if(reserved.code!=='granted'||reserved.lease?.fence!==fence)return fail();
  return a.apply({type:'begin',...ref});
 }
 observeActive(group:string,l:AdmissionLease){return this.authority(group).observeActive(l);}
 quarantine(group:string){return this.authority(group).apply({type:'uncertain',...ref});}
 inspect(group:string){return this.authority(group).inspect();}
 async reconcile(group:string,variant:string){
  if(!groups.includes(group)||!['exact','fence','ordinary','deny','lost'].includes(variant)||this.recovering)return fail();
  // Only one local recovery operator invocation at a time. This guard
  // is not a durable multi-owner lock; the prepared authority still
  // compares the exact historical lease and checkpoint.
  this.recovering=true;
  let armed=false;
  try{
   const verifier=createSyntheticRecoveryVerifier(scope,barrierId,{readSealed:()=>this.env.BROKER.getByName(group).readSealed(group)},async()=>identity,async(evidence,lease)=>{
    const response=await this.env.SYNTHETIC.fetch(new Request('https://synthetic.fixture.invalid/approve',{method:'POST',redirect:'manual',headers:{'content-type':'application/json'},body:JSON.stringify({group,body:{evidence,lease,variant}})}));
    if(response.status!==200)return false;
    const result=await response.json() as {approved?:boolean};
    if(result.approved!==true)return false;
    if(variant==='lost')armed=true;
    return true;
   });
   const a=this.authority(group,verifier,()=>{if(!armed)return false;armed=false;return true;});
   return await a.settle({...ref,type:variant==='ordinary'?'settled':'reconciled',fence:variant==='fence'?99:ref.fence});
  }finally{this.recovering=false;}
 }
 async reuse(group:string){
  if(this.recovering)return fail();
  const {fence,...r}=ref;
  return this.authority(group).apply({type:'acquire',...r});
 }
}
export class SyntheticBrokerFixture extends DurableObject<Env>{
 private owner:Awaited<ReturnType<typeof createSyntheticExecutionBroker>>|undefined;
 private registrationAttempted=false;
 private freezeSeen=false;
 private lostStart=false;
 private lostFreeze=false;
 async provision(){await seed(storage(this.ctx),initialExecutionLedger(config.authorityId,identity.epoch,100));}
 private async synthetic(group:string,action:string,body:unknown){
  const r=await this.env.SYNTHETIC.fetch(new Request('https://synthetic.fixture.invalid/'+action,{method:'POST',redirect:'manual',headers:{'content-type':'application/json'},body:JSON.stringify({group,body})}));
  if(r.status!==200)return fail();return r.json();
 }
 private ledger(group:string){
  const port=durableAdmissionPersistence(storage(this.ctx));
  return createExecutionLedger(config.authorityId,identity.epoch,port,()=>100,async(snapshot,snapshotDigest)=>await this.synthetic(group,'proof',{snapshot,snapshotDigest}) as RecoveryObservation);
 }
 async readSealed(group:string){if(!groups.includes(group))return fail();return this.ledger(group).readSealed();}
 async exercise(group:string,action:string){
  if(!groups.includes(group))return fail();
  if(action==='inspect')return this.ledger(group).inspect();
  if(action==='freezeSeen')return {seen:this.freezeSeen};
  if(action==='register'){
   if(this.registrationAttempted)return fail();this.registrationAttempted=true;
   const ledger=this.ledger(group);
   const authority={observeActive:(l:AdmissionLease)=>this.env.ADMISSION.getByName(group).observeActive(group,l)};
   const authorization=createExecutionAuthorization(identity,authority,ledger,async()=>identity,()=>100);
   const guarded={...authorization,async start(s:ExecutionScope,n:number,d:string){
    const result=await authorization.start(s,n,d);return result;
   }};
   const delayed={...guarded,start:async(s:ExecutionScope,n:number,d:string)=>{
    const result=await guarded.start(s,n,d);
    if(group==='lost'&&!this.lostStart){this.lostStart=true;return fail();}
    if(group==='entry')await this.synthetic(group,'entry',{sequence:n,intentDigest:d});
    return result;
   }};
   const brokerLedger={...ledger,apply:async(c:Parameters<typeof ledger.apply>[0])=>{
    const result=await ledger.apply(c);
    if(group==='freeze-lost'&&c.type==='freeze'&&!this.lostFreeze){this.lostFreeze=true;return fail();}
    return result;
   }};
   this.owner=await createSyntheticExecutionBroker(scope,delayed,brokerLedger,()=>100,async(call)=>{
    // Synthetic initiation only. No real provider credential or API.
    const snapshot=await ledger.inspect();
    const result=await this.synthetic(group,'effect',{call,snapshot});
    return result.digest;
   });
   return {code:'registered'};
  }
  const owner=this.owner;if(!owner)return fail();
  if(action==='exercise')return owner.exercise(h);
  if(action==='freeze'){
   // The broker closes synchronously before returning this promise.
   const pending=owner.freeze(barrierId);this.freezeSeen=true;return pending;
  }
  if(action==='certify')return owner.certify(barrierId);
  return fail();
 }
}
export default{
 async fetch(request:Request,env:Env){
  try{
   const u=new URL(request.url);if(u.origin!=='https://ci.invalid'||u.pathname!=='/fixture'||u.search||request.method!=='POST')return fail();
   const {group,action}=await request.json() as {group:string;action:string};if(!groups.includes(group))return fail();
   const b=env.BROKER.getByName(group),a=env.ADMISSION.getByName(group),j=env.JOURNAL.getByName(group);
   if(action==='provision'){await a.provision();await j.provision();await b.provision();return Response.json({ok:true});}
   if(action==='activate')return Response.json(await a.activate(group));
   if(action==='quarantine')return Response.json(await a.quarantine(group));
   if(action==='capacity')return Response.json(await a.inspect(group));
   if(action==='journal')return Response.json(await j.status());
   if(action==='sealed')return Response.json(await b.readSealed(group));
   if(action==='reconcile'||action==='reconcile-fence'||action==='reconcile-ordinary'||action==='reconcile-deny'||action==='reconcile-lost'){
    return Response.json(await a.reconcile(group,action==='reconcile'?'exact':action.slice('reconcile-'.length)));
   }
   if(action==='reuse')return Response.json(await a.reuse(group));
   return Response.json(await b.exercise(group,action));
  }catch{return Response.json({error:'FIXTURE_BROKER_UNAVAILABLE'},{status:503});}
 }
};
