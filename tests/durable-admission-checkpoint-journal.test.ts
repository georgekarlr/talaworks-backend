import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createAdmissionAuthority,initialAdmissionRecord,type AdmissionPersistence} from '../src/workers/distributed-admission-authority.ts';
import {admissionCheckpoint,checkpointedAdmissionPersistence} from '../src/workers/admission-checkpoint.ts';
import {createDurableCheckpointJournal,initialCheckpointJournal} from '../src/workers/durable-admission-checkpoint-journal.ts';
import {createAdmissionLifecycle} from '../src/workers/admission-lifecycle.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const config={authorityId:uid(100),policy:{storageLimit:1,cleanupLimit:1,leaseMs:1000}};
const actor={principalId:uid(1),sessionId:uid(2)};
const acquire={type:'acquire' as const,...actor,leaseId:uid(3),kind:'write' as const};
function fixture(t:TestContext){
 const dir=mkdtempSync(join(tmpdir(),'tw-independent-checkpoint-')),connections=new Set<DatabaseSync>();
 const initial=initialAdmissionRecord(config,100),head=admissionCheckpoint(initial,config.authorityId);
 function connect(name:string,seed?:string){
  const db=new DatabaseSync(join(dir,name+'.sqlite'));connections.add(db);
  db.exec('PRAGMA busy_timeout=2000; PRAGMA synchronous=FULL;');
  if(seed!==undefined){db.exec('PRAGMA journal_mode=WAL; CREATE TABLE state (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL);');db.prepare('INSERT INTO state VALUES(1,?)').run(seed);}
  let fault:'before'|'after'|null=null;
  const raw=()=>db.prepare('SELECT value FROM state WHERE id=1').get()?.value as string;
  const store:AdmissionPersistence={async transaction(work){
   db.exec('BEGIN IMMEDIATE');let committed=false;
   try{
    work({read:raw,write:value=>{assert.equal(db.prepare('UPDATE state SET value=? WHERE id=1').run(value).changes,1);}});
    if(fault==='before'){fault=null;throw Error('fixture before');}
    db.exec('COMMIT');committed=true;
    if(fault==='after'){fault=null;throw Error('fixture after');}
   }finally{if(!committed)db.exec('ROLLBACK');}
  }};
  return {store,raw,restore:(s:string)=>db.prepare('UPDATE state SET value=? WHERE id=1').run(s),fault:(f:'before'|'after')=>{fault=f;},close(){if(connections.delete(db))db.close();}};
 }
 const a=connect('admission',initial),j=connect('journal',initialCheckpointJournal(head));
 let proof=false,seq=200;
 const setup=(admission:ReturnType<typeof connect>,journal:ReturnType<typeof connect>)=>{
  const checkpoint=createDurableCheckpointJournal(config.authorityId,journal.store,async()=>{if(!proof)throw Error('no termination evidence');return admissionCheckpoint(admission.raw(),config.authorityId);},()=>uid(seq++));
  const authority=createAdmissionAuthority(config,checkpointedAdmissionPersistence(config.authorityId,admission.store,checkpoint.journal),()=>100,async()=>true);
  return {admission,journal,checkpoint,authority};
 };
 t.after(()=>{for(const db of connections)db.close();rmSync(dir,{recursive:true,force:true});});
 return {...setup(a,j),initial,proof:(v:boolean)=>{proof=v;},restart(){a.close();j.close();return setup(connect('admission'),connect('journal'));}};
}
test('integrated lease lifecycle commits independent checkpoint before acknowledging result',async t=>{
 const f=fixture(t),run=createAdmissionLifecycle(f.authority,async()=>actor,()=>100,()=>uid(3));
 assert.equal(await run('write',new AbortController().signal,async(l)=>{assert.equal(l.phase,'active');return 'verified';}),'verified');
 const state=JSON.parse(f.admission.raw()),journal=JSON.parse(f.journal.raw());
 assert.equal(state.revision,4);assert.equal(journal.pending,null);assert.equal(journal.head.revision,4);
 assert.deepEqual(journal.head,admissionCheckpoint(f.admission.raw(),config.authorityId));
 const restarted=f.restart();assert.deepEqual(await restarted.authority.inspect(),{storage:0,cleanup:0,quarantined:0});
});
test('pending journal survives restart and unchanged recovery requires trusted evidence',async t=>{
 const f=fixture(t);f.admission.fault('before');await assert.rejects(f.authority.apply(acquire));
 const restarted=f.restart();await assert.rejects(restarted.authority.apply(acquire));
 await assert.rejects(restarted.checkpoint.recoverUnchanged());
 f.proof(true);assert.equal(await restarted.checkpoint.recoverUnchanged(),true);
 assert.equal((await restarted.authority.apply(acquire)).code,'granted');
 assert.equal(JSON.parse(restarted.journal.raw()).pending,null);
});
test('committed but unacknowledged admission cannot use unchanged recovery',async t=>{
 const f=fixture(t);f.admission.fault('after');await assert.rejects(f.authority.apply(acquire));
 const restarted=f.restart();f.proof(true);
 await assert.rejects(restarted.checkpoint.recoverUnchanged());await assert.rejects(restarted.authority.apply(acquire));
 assert.equal(JSON.parse(restarted.admission.raw()).state.leases.length,1);assert.ok(JSON.parse(restarted.journal.raw()).pending);
});
test('restore of admission snapshot alone cannot restore independent journal',async t=>{
 const f=fixture(t);assert.equal((await f.authority.apply(acquire)).code,'granted');
 f.admission.restore(f.initial);
 const restarted=f.restart();await assert.rejects(restarted.authority.apply({...acquire,leaseId:uid(4)}));
 f.proof(true);await assert.rejects(restarted.checkpoint.recoverUnchanged());
 assert.equal(JSON.parse(restarted.journal.raw()).head.revision,1);
});
test('journal lost claim acknowledgment survives restart; competing/stale tickets cannot advance',async t=>{
 const f=fixture(t);f.journal.fault('after');await assert.rejects(f.authority.apply(acquire));
 const restarted=f.restart();assert.ok(JSON.parse(restarted.journal.raw()).pending);await assert.rejects(restarted.authority.apply(acquire));
 f.proof(true);assert.equal(await restarted.checkpoint.recoverUnchanged(),true);
 const t1=await restarted.checkpoint.journal.claim(config.authorityId);
 await assert.rejects(restarted.checkpoint.journal.claim(config.authorityId));
 assert.equal(await restarted.checkpoint.recoverUnchanged(),true);
 const t2=await restarted.checkpoint.journal.claim(config.authorityId);
 assert.notEqual(t1.ticketId,t2.ticketId);
 await assert.rejects(restarted.checkpoint.journal.advance(t1,{...t1.head,revision:1}));
 assert.equal(JSON.parse(restarted.journal.raw()).pending,t2.ticketId);
});
test('corrupt journal and lost journal advance acknowledgment do not fabricate grants',async t=>{
 const f=fixture(t);
 const original=f.journal.raw();f.journal.restore('invalid');await assert.rejects(f.authority.apply(acquire));assert.equal(f.journal.raw(),'invalid');f.journal.restore(original);
 // Fault only after the journal claim completes, on the advance commit.
 const port={claim:f.checkpoint.journal.claim,async advance(...args:Parameters<typeof f.checkpoint.journal.advance>){f.journal.fault('after');return f.checkpoint.journal.advance(...args);}};
 const a=createAdmissionAuthority(config,checkpointedAdmissionPersistence(config.authorityId,f.admission.store,port),()=>100,async()=>true);
 await assert.rejects(a.apply(acquire));const restarted=f.restart();
 assert.equal(JSON.parse(restarted.journal.raw()).pending,null);
 assert.equal(JSON.parse(restarted.journal.raw()).head.revision,1);
 assert.equal((await restarted.authority.apply(acquire)).code,'conflict');
});
