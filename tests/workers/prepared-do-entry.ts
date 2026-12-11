// CI ONLY. Separate SQLite Durable Object classes exercise the real
// checkpoint and admission ports. Synthetic proof is NOT hosted evidence.
import {DurableObject} from 'cloudflare:workers';
import {durableAdmissionPersistence,type AdmissionObjectStorage} from '../../src/workers/durable-admission-persistence.ts';
import {createAdmissionAuthority,initialAdmissionRecord} from '../../src/workers/distributed-admission-authority.ts';
import {createPreparedCheckpointJournal,initialPreparedJournal} from '../../src/workers/prepared-admission-journal.ts';
import {admissionCheckpoint,type Head} from '../../src/workers/admission-checkpoint.ts';
import {preparedAdmissionPersistence} from '../../src/workers/prepared-admission-persistence.ts';
import type {PreparedTicket} from '../../src/workers/prepared-admission-journal.ts';
import {createAdmissionLifecycle} from '../../src/workers/admission-lifecycle.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const config={authorityId:uid(100),policy:{storageLimit:2,cleanupLimit:1,leaseMs:1000}};
const seed=initialAdmissionRecord(config,100);
const groups=['normal','rollback','committed','claim','prepare','advance','restored','tampered','missing'];
type Group=string;
type Input={action:string;group:Group;n?:number;fault?:'admission-before'|'admission-after'|'claim-after'|'prepare-after'|'advance-after';proof?:boolean;now?:number};
type JournalStub={provision:()=>Promise<void>;claim:(id:string,fault:boolean)=>Promise<PreparedTicket>;prepare:(t:PreparedTicket,h:Head,fault:boolean)=>Promise<boolean>;advance:(t:PreparedTicket,h:Head,fault:boolean)=>Promise<boolean>;recover:(group:string,proof:boolean)=>Promise<string>;status:()=>Promise<unknown>};
type AdmissionStub={provision:()=>Promise<void>;observe:()=>Promise<Head>;exercise:(input:Input)=>Promise<unknown>;restoreFixture:()=>Promise<void>;tamperFixture:()=>Promise<void>};
type Env={JOURNAL:{getByName:(name:string)=>JournalStub};ADMISSION:{getByName:(name:string)=>AdmissionStub}};
function storage(ctx:{storage:unknown}){return ctx.storage as AdmissionObjectStorage;}
async function provision(s:AdmissionObjectStorage,raw:string){
 s.transactionSync(()=>{
  s.sql.exec('CREATE TABLE IF NOT EXISTS admission (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL)');
  s.sql.exec('INSERT INTO admission VALUES(1,?)',raw);
 });
 await s.sync();
}
function read(s:AdmissionObjectStorage){
 const rows=s.sql.exec('SELECT value FROM admission WHERE id=1').toArray();
 if(rows.length!==1||typeof rows[0].value!=='string')throw Error('fixture missing');
 return rows[0].value;
}
export class PreparedJournalFixture extends DurableObject<Env>{
 async provision(){await provision(storage(this.ctx),initialPreparedJournal(admissionCheckpoint(seed,config.authorityId)));}
 private journal(fault=false){
  const port=durableAdmissionPersistence(storage(this.ctx));
  return createPreparedCheckpointJournal(config.authorityId,{async transaction(work){await port.transaction(work);if(fault)throw Error('fixture lost journal acknowledgment');}},async()=>{throw Error('recovery disabled');}).journal;
 }
 claim(id:string,fault:boolean){return this.journal(fault).claim(id);}
 prepare(t:PreparedTicket,h:Head,fault:boolean){return this.journal(fault).prepare(t,h);}
 advance(t:PreparedTicket,h:Head,fault:boolean){return this.journal(fault).advance(t,h);}
 async status(){
  const s=storage(this.ctx),r=JSON.parse(read(s));return {revision:r.head.revision,pending:r.pending!==null,prepared:r.pending?.successor!==null&&r.pending?.successor!==undefined,sequence:r.sequence};
 }
 async recover(group:string,proof:boolean){
  // Synthetic operator proof only. No call is initiated from an admission
  // object's pending transaction. The test explicitly stops work/restarts.
  if(!groups.includes(group)||proof!==true)throw Error('fixture proof denied');
  const j=createPreparedCheckpointJournal(config.authorityId,durableAdmissionPersistence(storage(this.ctx)),async()=>this.env.ADMISSION.getByName(group).observe());
  return j.recover();
 }
}
export class PreparedAdmissionFixture extends DurableObject<Env>{
 async provision(){await provision(storage(this.ctx),seed);}
 async observe(){return admissionCheckpoint(read(storage(this.ctx)),config.authorityId);}
 async restoreFixture(){
  const s=storage(this.ctx);
  s.transactionSync(()=>{s.sql.exec('UPDATE admission SET value=? WHERE id=1',seed);});await s.sync();
 }
 async tamperFixture(){
  const s=storage(this.ctx);
  s.transactionSync(()=>{const value=JSON.parse(read(s));value.state.leases=[];s.sql.exec('UPDATE admission SET value=? WHERE id=1',JSON.stringify(value));});await s.sync();
 }
 async exercise(input:Input){
  if(!groups.includes(input.group))throw Error('fixture scope');
  const port=durableAdmissionPersistence(storage(this.ctx)),stub=this.env.JOURNAL.getByName(input.group);
  let transactionNumber=0;
  const checkpoint=preparedAdmissionPersistence(config.authorityId,{async transaction(work){
   const commit=++transactionNumber===2;
   await port.transaction(tx=>{work(tx);if(commit&&input.fault==='admission-before')throw Error('fixture rollback');});
   if(commit&&input.fault==='admission-after')throw Error('fixture lost admission acknowledgment');
  }},{
   claim:id=>stub.claim(id,input.fault==='claim-after'),
   prepare:(ticket,next)=>stub.prepare(ticket,next,input.fault==='prepare-after'),
   advance:(ticket,next)=>stub.advance(ticket,next,input.fault==='advance-after')
  });
  const clock=()=>input.now??100;
  const authority=createAdmissionAuthority(config,checkpoint,clock,async()=>input.proof===true);
  if(input.action==='inspect')return authority.inspect();
  const n=input.n;
  if(!Number.isSafeInteger(n)||n!<1||n!>99)throw Error('fixture actor');
  const actor={principalId:uid(n!),sessionId:uid(n!+100)};
  if(input.action==='acquire')return authority.apply({type:'acquire',...actor,leaseId:uid(n!+1000),kind:'write'});
  if(input.action==='run'){
   const run=createAdmissionLifecycle(authority,async()=>actor,clock);
   return run('write',new AbortController().signal,async(l,s)=>{
    if(l.phase!=='active'||s.aborted)throw Error('fixture invalid lease');
    return {code:'synthetic-work-completed'};
   });
  }
  throw Error('fixture action');
 }
}
export default{
 async fetch(request:Request,env:Env){
  try{
   if(request.method!=='POST'||new URL(request.url).pathname!=='/fixture')throw Error('fixture route');
   const input=await request.json() as Input;
   if(!groups.includes(input.group))throw Error('fixture group');
   const a=env.ADMISSION.getByName(input.group),j=env.JOURNAL.getByName(input.group);
   switch(input.action){
    case 'provision':await a.provision();await j.provision();return Response.json({code:'provisioned'});
    case 'status':return Response.json(await j.status());
    case 'observe':return Response.json(await a.observe());
    case 'restore':await a.restoreFixture();return Response.json({code:'restored'});
    case 'tamper':await a.tamperFixture();return Response.json({code:'tampered'});
    case 'recover':return Response.json({recovered:await j.recover(input.group,input.proof===true)});
    default:return Response.json(await a.exercise(input));
   }
  }catch{return Response.json({error:'ADMISSION_AUTHORITY_UNAVAILABLE'},{status:503});}
 }
};
