// CI-only private five-object runtime fixture. The coordinator owns all
// operations in each synthetic group. RPC read + exact CAS models an
// exclusive fixture port, NOT a general distributed transaction adapter.
// Five objects share the local runtime/restore domain; no hosted proof.
import {DurableObject} from 'cloudflare:workers';
import {durableAdmissionPersistence,type AdmissionObjectStorage} from '../../src/workers/durable-admission-persistence.ts';
import {createAdmissionAuthority,initialAdmissionRecord,type AdmissionPersistence} from '../../src/workers/distributed-admission-authority.ts';
import {admissionCheckpoint} from '../../src/workers/admission-checkpoint.ts';
import {createPreparedCheckpointJournal,initialPreparedJournal} from '../../src/workers/prepared-admission-journal.ts';
import {preparedAdmissionPersistence} from '../../src/workers/prepared-admission-persistence.ts';
import {createExecutionLedger,initialExecutionLedger,type ExecutionScope} from '../../src/workers/execution-recovery-ledger.ts';
import {initialRecoveryWitness,type WitnessHead} from '../../src/workers/monotonic-recovery-witness.ts';
import {initialRecoveryAnchor} from '../../src/workers/recovery-witness-anchor.ts';
import {inspectSyntheticCheckpoint,planSyntheticQuarantine,type RecoveryCheckpointBytes} from '../../src/workers/synthetic-witness-checkpoint.ts';
import {createSyntheticAnchoredCheckpoint} from '../../src/workers/synthetic-anchored-checkpoint.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const identity={authorityId:uid(100),epoch:3},policy={storageLimit:1,cleanupLimit:1,leaseMs:1000},config={...identity,policy},authorityConfig={authorityId:identity.authorityId,policy};
const h='a'.repeat(64),transitionId=uid(9),barrierId=uid(10);
const domains=['admission','journal','execution','witness','anchor'] as const;
type Domain=typeof domains[number];
type Snapshot=Readonly<Record<Domain,string>>;
const stages=['anchor:prepare','witness:prepare','execution','admission','journal','witness:advance','anchor:advance'];
const groups=['normal','restore','race','missing',...stages.map(s=>'lost-'+s),'rollback-execution','corrupt'];
const fail=():never=>{throw Error('FIXTURE_ANCHORED_CHECKPOINT_UNAVAILABLE');};
const bounded=(v:unknown):v is string=>typeof v==='string'&&v.length>0&&v.length<=32768&&new TextEncoder().encode(v).length<=32768;
type RecordStub={provision:(raw:string)=>Promise<void>;read:()=>Promise<string>;swap:(expected:string,next:string,rollback:boolean)=>Promise<void>};
type CoordinatorStub={exercise:(group:string,action:string)=>Promise<unknown>};
type Env={RECORD:{getByName:(name:string)=>RecordStub};COORDINATOR:{getByName:(name:string)=>CoordinatorStub};HOLD:{fetch:(request:Request)=>Promise<Response>}};
export class AnchoredRecordFixture extends DurableObject<Env>{
 private storage(){return this.ctx.storage as unknown as AdmissionObjectStorage;}
 async provision(raw:string){
  if(!bounded(raw))return fail();
  const s=this.storage();
  s.transactionSync(()=>{s.sql.exec('CREATE TABLE IF NOT EXISTS admission (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL)');s.sql.exec('INSERT INTO admission VALUES(1,?)',raw);});await s.sync();
 }
 async read(){
  const rows=this.storage().sql.exec('SELECT value FROM admission WHERE id=1').toArray();
  if(rows.length!==1||!bounded(rows[0].value))return fail();return rows[0].value;
 }
 async swap(expected:string,next:string,rollback:boolean){
  if(!bounded(expected)||!bounded(next)||typeof rollback!=='boolean')return fail();
  await durableAdmissionPersistence(this.storage()).transaction(tx=>{
   if(tx.read()!==expected)return fail();tx.write(next);if(rollback)return fail();
  });
 }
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
async function initial():Promise<Snapshot>{
 const seed=initialAdmissionRecord(authorityConfig,100);
 const a=cell(seed),j=cell(initialPreparedJournal(admissionCheckpoint(seed,identity.authorityId))),e=cell(initialExecutionLedger(identity.authorityId,identity.epoch,100));
 const journal=createPreparedCheckpointJournal(identity.authorityId,j.store,async()=>fail(),()=>uid(20));
 const authority=createAdmissionAuthority(authorityConfig,preparedAdmissionPersistence(identity.authorityId,a.store,journal.journal),()=>100,async()=>false);
 const grant=await authority.apply({type:'acquire',leaseId:uid(1),principalId:uid(2),sessionId:uid(3),kind:'write'});
 if(grant.code!=='granted'||!grant.lease)return fail();
 const {phase,expiresAt,...ref}=grant.lease;
 if((await authority.apply({type:'begin',...ref})).code!=='begun')return fail();
 const scope:ExecutionScope={...identity,...ref,expiresAt,method:'POST',path:'/api/v1/data-submissions/'+uid(4)+'/attachment-reservations/'+uid(5)+'/transfer',manifestDigest:h,intentDigest:h};
 const ledger=createExecutionLedger(identity.authorityId,identity.epoch,e.store,()=>100,async()=>fail());
 await ledger.apply({type:'register',scope});await ledger.apply({type:'start',scope,sequence:1,intentDigest:h});
 const bytes={admission:a.raw(),journal:j.raw(),execution:e.raw()};
 const witness=initialRecoveryWitness(identity,inspectSyntheticCheckpoint(config,bytes).vector);
 return Object.freeze({...bytes,witness,anchor:initialRecoveryAnchor(identity,JSON.parse(witness).head)});
}
function operational(s:Snapshot):RecoveryCheckpointBytes{return {admission:s.admission,journal:s.journal,execution:s.execution};}
export class AnchoredCoordinatorFixture extends DurableObject<Env>{
 private busy=false;
 private stub(group:string,k:Domain){return this.env.RECORD.getByName(group+':'+k);}
 private async snapshot(group:string):Promise<Snapshot>{
  const entries=await Promise.all(domains.map(async k=>[k,await this.stub(group,k).read()] as const));
  return Object.freeze(Object.fromEntries(entries) as Record<Domain,string>);
 }
 private port(group:string,k:Domain):AdmissionPersistence{
  return {transaction:async work=>{
   const stub=this.stub(group,k),raw=await stub.read();
   let next:string|undefined,read=false,open=true;
   try{
    const result=work({read(){if(!open||read||next!==undefined)return fail();read=true;return raw;},write(v){if(!open||!read||next!==undefined||!bounded(v))return fail();next=v;}});
    if(result!==undefined||!read||next===undefined)return fail();
   }finally{open=false;}
   const changed=raw!==next;
   const stage=changed&&(k==='anchor'||k==='witness')?k+(JSON.parse(next).pending?':prepare':':advance'):k;
   if(changed){
    // Assert both pending records exist before any operational mutation.
    // This is a fixture assertion under exclusive access, not fencing.
    if(k==='execution'||k==='admission'||k==='journal'){
     const a=await this.stub(group,'anchor').read(),w=await this.stub(group,'witness').read();
     if(a!==w||!JSON.parse(a).pending)return fail();
    }
   }
   await stub.swap(raw,next,changed&&k==='execution'&&group==='rollback-execution');
   if(changed&&group==='lost-'+stage)return fail();
   if(changed&&group==='race'&&stage==='anchor:prepare'){
    const response=await this.env.HOLD.fetch(new Request('https://hold.fixture.invalid/hold',{method:'POST',redirect:'manual',body:JSON.stringify({group,stage})}));
    if(response.status!==200)return fail();await response.text();
   }
  }};
 }
 async exercise(group:string,action:string){
  if(!groups.includes(group))return fail();
  // Read-only diagnostic snapshot may be observed during held prepare.
  if(action==='snapshot')return this.snapshot(group);
  if(this.busy)return fail();this.busy=true;
  try{
   if(action==='provision'){
    if(group==='missing')return fail();
    const raw=await initial();for(const k of domains)await this.stub(group,k).provision(raw[k]);return {ok:true};
   }
   if(action==='restore'){
    if(group!=='restore')return fail();
    const raw=await initial(),current=await this.snapshot(group);
    if(JSON.parse(current.anchor).head.sequence!==1||current.anchor!==current.witness||JSON.parse(current.anchor).pending!==null)return fail();
    for(const k of ['admission','journal','execution','witness'] as const)await this.stub(group,k).swap(current[k],raw[k],false);
    return {ok:true};
   }
   if(action==='corrupt'){
    if(group!=='corrupt')return fail();
    const stub=this.stub(group,'anchor'),raw=await stub.read();await stub.swap(raw,raw+' ',false);return {ok:true};
   }
   if(action==='plan'){
    const raw=await this.snapshot(group);return planSyntheticQuarantine(config,operational(raw),transitionId,barrierId,101);
   }
   const stores=Object.fromEntries(domains.map(k=>[k,this.port(group,k)])) as Record<Domain,AdmissionPersistence>;
   const app=createSyntheticAnchoredCheckpoint(config,stores);
   if(action==='inspect')return app.inspect();
   if(action==='apply'){
    // Trusted fixture-derived genesis expectation, never caller-supplied
    // checkpoint bytes or arbitrary successor.
    const expected=JSON.parse((await initial()).witness).head as WitnessHead;
    return app.applyQuarantine(expected,transitionId,barrierId,101);
   }
   return fail();
  }finally{this.busy=false;}
 }
}
export default{
 async fetch(request:Request,env:Env){
  try{
   const u=new URL(request.url);if(u.origin!=='https://ci.invalid'||u.pathname!=='/fixture'||u.search||request.method!=='POST')return fail();
   const body=await request.json() as {group:string;action:string};
   if(!body||Object.keys(body).sort().join(',')!=='action,group'||!groups.includes(body.group)||typeof body.action!=='string')return fail();
   return Response.json(await env.COORDINATOR.getByName(body.group).exercise(body.group,body.action));
  }catch{return Response.json({error:'FIXTURE_ANCHORED_CHECKPOINT_UNAVAILABLE'},{status:503});}
 }
};
