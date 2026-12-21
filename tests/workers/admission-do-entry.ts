// CI ONLY. This exported object and its fixture operations never enter the
// reviewed production bundle. All IDs, policy, clock and proof are synthetic.
import {DurableObject} from 'cloudflare:workers';
import {durableAdmissionPersistence,type AdmissionObjectStorage} from '../../src/workers/durable-admission-persistence.ts';
import {createAdmissionAuthority,initialAdmissionRecord} from '../../src/workers/distributed-admission-authority.ts';
import type {AdmissionLease} from '../../src/workers/distributed-storage-admission.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const config={authorityId:uid(100),policy:{storageLimit:2,cleanupLimit:1,leaseMs:1000}};
type Input={action:string;n?:number;kind?:'read'|'write'|'cleanup';lease?:AdmissionLease;now?:number;fault?:'before'|'after';faultTransaction?:number;proof?:boolean};
export class AdmissionFixture extends DurableObject {
 async exercise(input:Input){
  const storage=this.ctx.storage as unknown as AdmissionObjectStorage;
  if(input.action==='provision'){
   // Explicit synthetic setup only, never an automatic missing-state fallback.
   storage.transactionSync(()=>{
    storage.sql.exec('CREATE TABLE IF NOT EXISTS admission (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL)');
    storage.sql.exec('INSERT INTO admission VALUES(1,?)',initialAdmissionRecord(config,100));
   });
   await storage.sync();return {code:'provisioned'};
  }
  const port=durableAdmissionPersistence(storage);
  let transactionNumber=0;
  const authority=createAdmissionAuthority(config,{async transaction(work){
   const fault=++transactionNumber===(input.faultTransaction??1)?input.fault:undefined;
   await port.transaction(tx=>{work(tx);if(fault==='before')throw Error('fixture rollback');});
   if(fault==='after')throw Error('fixture lost ack');
  }},()=>input.now??100,async()=>input.proof===true);
  if(input.action==='inspect')return authority.inspect();
  if(input.action==='acquire'&&Number.isSafeInteger(input.n)&&input.n!>=1&&input.n!<=99){
   const n=input.n!;
   return authority.apply({type:'acquire',principalId:uid(n),sessionId:uid(n+100),leaseId:uid(n+1000),kind:input.kind??'write'});
  }
  const l=input.lease;if(!l)throw Error('fixture invalid');
  const ref={leaseId:l.leaseId,fence:l.fence,principalId:l.principalId,sessionId:l.sessionId,kind:l.kind};
  switch(input.action){
   case 'begin':case 'renew':case 'uncertain':case 'release_unused':return authority.apply({type:input.action,...ref});
   case 'settled':case 'reconciled':return authority.settle({type:input.action,...ref});
   default:throw Error('fixture invalid');
  }
 }
}
export default {
 async fetch(request:Request,env:{ADMISSION_FIXTURE:{getByName:(name:string)=>{exercise:(input:Input)=>Promise<unknown>}}}){
  // Fixed local fixture paths, no production routing or credentials.
  const path=new URL(request.url).pathname;
  if(request.method!=='POST'||!['/primary','/unprovisioned'].includes(path))return Response.json({error:'FIXTURE_UNAVAILABLE'},{status:503});
  try{return Response.json(await env.ADMISSION_FIXTURE.getByName(path).exercise(await request.json() as Input));}
  catch{return Response.json({error:'ADMISSION_AUTHORITY_UNAVAILABLE'},{status:503});}
 }
};
