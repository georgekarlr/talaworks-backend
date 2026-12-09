// CI-only local workerd fixture. Dedicated SQLite object per case. The
// synthetic independent verifier is a private service binding, not a hosted
// provider cessation oracle. No production entrypoint imports this file.
import {DurableObject} from 'cloudflare:workers';
import {durableAdmissionPersistence,type AdmissionObjectStorage} from '../../src/workers/durable-admission-persistence.ts';
import {createExecutionLedger,initialExecutionLedger,type ExecutionScope,type RecoveryObservation} from '../../src/workers/execution-recovery-ledger.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const id=uid(1),epoch=3,barrierId=uid(9),h='a'.repeat(64),j='b'.repeat(64);
const groups=['normal','rollback','lost','freeze-lost','proof-lost','race','unknown','missing','corrupt'];
const ref:ExecutionScope={authorityId:id,epoch,leaseId:uid(2),fence:5,principalId:uid(3),sessionId:uid(4),kind:'write',method:'POST',path:'/api/v1/data-submissions/'+uid(5)+'/attachment-reservations/'+uid(6)+'/transfer',manifestDigest:h,intentDigest:j,expiresAt:200};
type Input={group:string;action:string;fault?:'before'|'after';now?:number;sequence?:number;variant?:'fence'|'session';outcome?:'acknowledged'|'unknown'};
type Stub={provision:()=>Promise<void>;exercise:(input:Input)=>Promise<unknown>;corrupt:()=>Promise<void>};
type Env={LEDGER:{getByName:(name:string)=>Stub};PROOF:{fetch:(request:Request)=>Promise<Response>}};
const fail=():never=>{throw Error('FIXTURE_EXECUTION_UNAVAILABLE');};
export class ExecutionLedgerFixture extends DurableObject<Env>{
 private storage(){return this.ctx.storage as unknown as AdmissionObjectStorage;}
 async provision(){
  const s=this.storage();
  s.transactionSync(()=>{
   s.sql.exec('CREATE TABLE IF NOT EXISTS admission (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL)');
   s.sql.exec('INSERT INTO admission VALUES(1,?)',initialExecutionLedger(id,epoch,100));
  });
  await s.sync();
 }
 async corrupt(){
  const s=this.storage();
  s.transactionSync(()=>{s.sql.exec('UPDATE admission SET value=value||? WHERE id=1',' ');});await s.sync();
 }
 async exercise(input:Input){
  if(!groups.includes(input.group))return fail();
  const port=durableAdmissionPersistence(this.storage());
  let count=0;
  const ledger=createExecutionLedger(id,epoch,{async transaction(work){
   // certify has a read/pin transaction followed by the compare-and-stage
   // transaction. Inject faults only at the latter, not at inspection.
   const target=++count===(input.action==='certify'?2:1);
   await port.transaction(tx=>{work(tx);if(target&&input.fault==='before')return fail();});
   if(target&&input.fault==='after')return fail();
  }},()=>input.now??100,async(snapshot,snapshotDigest)=>{
   const response=await this.env.PROOF.fetch(new Request('https://proof.fixture.invalid/verify',{method:'POST',redirect:'manual',headers:{'content-type':'application/json'},body:JSON.stringify({group:input.group,snapshot,snapshotDigest})}));
   if(response.status!==200)return fail();
   return await response.json() as RecoveryObservation;
  });
  const scope=input.variant==='fence'?{...ref,fence:6}:input.variant==='session'?{...ref,sessionId:uid(99)}:ref;
  const sequence=input.sequence??1;
  switch(input.action){
   case 'inspect':return ledger.inspect();
   case 'register':return ledger.apply({type:'register',scope});
   case 'start':return ledger.apply({type:'start',scope,sequence,intentDigest:h});
   case 'observe':{
    const outcome=input.outcome??'acknowledged';
    return ledger.apply({type:'observe',scope,sequence,intentDigest:h,outcome,resultDigest:outcome==='acknowledged'?j:null});
   }
   case 'freeze':return ledger.apply({type:'freeze',scope,barrierId});
   case 'certify':return ledger.certify(barrierId);
   default:return fail();
  }
 }
}
export default{
 async fetch(request:Request,env:Env){
  try{
   const u=new URL(request.url);
   if(u.origin!=='https://ci.invalid'||u.pathname!=='/fixture'||u.search||request.method!=='POST')return fail();
   const input=await request.json() as Input;
   if(!groups.includes(input.group))return fail();
   const stub=env.LEDGER.getByName(input.group);
   if(input.action==='provision'){await stub.provision();return Response.json({ok:true});}
   if(input.action==='corrupt'){if(input.group!=='corrupt')return fail();await stub.corrupt();return Response.json({ok:true});}
   return Response.json(await stub.exercise(input));
  }catch{return Response.json({error:'FIXTURE_EXECUTION_UNAVAILABLE'},{status:503});}
 }
};
