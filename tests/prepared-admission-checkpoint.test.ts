import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createAdmissionAuthority,initialAdmissionRecord,type AdmissionPersistence} from '../src/workers/distributed-admission-authority.ts';
import {admissionCheckpoint} from '../src/workers/admission-checkpoint.ts';
import {createPreparedCheckpointJournal,initialPreparedJournal,type PreparedJournal} from '../src/workers/prepared-admission-journal.ts';
import {preparedAdmissionPersistence} from '../src/workers/prepared-admission-persistence.ts';
import {createAdmissionLifecycle} from '../src/workers/admission-lifecycle.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const cfg={authorityId:uid(100),policy:{storageLimit:1,cleanupLimit:1,leaseMs:1000}};
const actor={principalId:uid(1),sessionId:uid(2)},acquire={type:'acquire' as const,...actor,leaseId:uid(3),kind:'write' as const};
function fixture(t:TestContext){
 const dir=mkdtempSync(join(tmpdir(),'tw-prepared-')),dbs=new Set<DatabaseSync>();
 const initial=initialAdmissionRecord(cfg,100);
 function connect(name:string,seed?:string){
  const db=new DatabaseSync(join(dir,name+'.sqlite'));dbs.add(db);db.exec('PRAGMA busy_timeout=2000; PRAGMA synchronous=FULL;');
  if(seed!==undefined){db.exec('PRAGMA journal_mode=WAL; CREATE TABLE state (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL);');db.prepare('INSERT INTO state VALUES(1,?)').run(seed);}
  let fault:'before'|'after'|null=null,skip=0;
  const raw=()=>db.prepare('SELECT value FROM state WHERE id=1').get()?.value as string;
  const store:AdmissionPersistence={async transaction(work){
   db.exec('BEGIN IMMEDIATE');let committed=false;
   const inject=skip===0?fault:null;if(skip>0)skip--;
   try{
    work({read:raw,write:v=>{assert.equal(db.prepare('UPDATE state SET value=? WHERE id=1').run(v).changes,1);}});
    if(inject==='before'){fault=null;throw Error('fixture before');}
    db.exec('COMMIT');committed=true;
    if(inject==='after'){fault=null;throw Error('fixture after');}
   }finally{if(!committed)db.exec('ROLLBACK');}
  }};
  return {store,raw,restore:(v:string)=>db.prepare('UPDATE state SET value=? WHERE id=1').run(v),fault:(f:'before'|'after',after=0)=>{fault=f;skip=after;},close(){if(dbs.delete(db))db.close();}};
 }
 let a=connect('admission',initial),j=connect('journal',initialPreparedJournal(admissionCheckpoint(initial,cfg.authorityId)));
 let proof=false,hook:undefined|(()=>Promise<void>);
 const setup=()=>{
  const checkpoint=createPreparedCheckpointJournal(cfg.authorityId,j.store,async()=>{if(!proof)throw Error('no cessation proof');const observed=admissionCheckpoint(a.raw(),cfg.authorityId);await hook?.();return observed;},()=>uid(200)); // deliberately reuse ID: sequence must protect
  const authority=createAdmissionAuthority(cfg,preparedAdmissionPersistence(cfg.authorityId,a.store,checkpoint.journal),()=>100,async()=>true);
  return {admission:a,journal:j,checkpoint,authority};
 };
 t.after(()=>{for(const db of dbs)db.close();rmSync(dir,{recursive:true,force:true});});
 return {...setup(),initial,proof:(v:boolean)=>{proof=v;},holdProof:(v:()=>Promise<void>)=>{hook=v;},restart(){a.close();j.close();a=connect('admission');j=connect('journal');return setup();}};
}
test('prepared digest is persisted before exact admission commit and lifecycle completes',async t=>{
 const f=fixture(t);let prepared=0;
 const j:PreparedJournal={...f.checkpoint.journal,async prepare(ticket,next){
  assert.equal(f.admission.raw(),f.initial);const result=await f.checkpoint.journal.prepare(ticket,next);
  assert.deepEqual(JSON.parse(f.journal.raw()).pending.successor,next);prepared++;return result;
 }};
 const a=createAdmissionAuthority(cfg,preparedAdmissionPersistence(cfg.authorityId,f.admission.store,j),()=>100,async()=>true);
 assert.equal((await a.apply(acquire)).code,'granted');assert.equal(prepared,1);
 assert.deepEqual(JSON.parse(f.journal.raw()).head,admissionCheckpoint(f.admission.raw(),cfg.authorityId));
 const other=fixture(t),run=createAdmissionLifecycle(other.authority,async()=>actor,()=>100,()=>uid(3));
 assert.equal(await run('write',new AbortController().signal,async()=>42),42);
 assert.equal(JSON.parse(other.journal.raw()).head.revision,4);assert.equal(JSON.parse(other.journal.raw()).pending,null);
});
test('lost prepare acknowledgment leaves old admission state and blocks work until verified recovery',async t=>{
 const f=fixture(t);f.journal.fault('after',1);
 await assert.rejects(f.authority.apply(acquire));assert.equal(f.admission.raw(),f.initial);
 const r=f.restart();assert.ok(JSON.parse(r.journal.raw()).pending.successor);
 await assert.rejects(r.authority.apply(acquire));await assert.rejects(r.checkpoint.recover());
 f.proof(true);assert.equal(await r.checkpoint.recover(),'unchanged');
 assert.equal((await r.authority.apply(acquire)).code,'granted');
});
test('pre-commit failure recovers old head; committed unacknowledged successor preserves lease and fence',async t=>{
 for(const mode of ['before','after'] as const){
  const f=fixture(t);f.admission.fault(mode,1);
  await assert.rejects(f.authority.apply(acquire));const r=f.restart(),pending=JSON.parse(r.journal.raw()).pending;
  assert.equal(pending.successor.revision,1);await assert.rejects(r.authority.apply(acquire));
  f.proof(true);assert.equal(await r.checkpoint.recover(),mode==='before'?'unchanged':'committed');
  assert.equal((await r.authority.apply(acquire)).code,mode==='before'?'granted':'conflict');
  assert.equal(JSON.parse(r.admission.raw()).state.leases.length,1);
  assert.deepEqual(JSON.parse(r.journal.raw()).head,admissionCheckpoint(r.admission.raw(),cfg.authorityId));
 }
});
test('wrong successor digest or unprepared newer state cannot be recovered',async t=>{
 for(const prepared of [true,false]){
  const f=fixture(t);
  if(prepared){f.admission.fault('after',1);await assert.rejects(f.authority.apply(acquire));}
  else await f.checkpoint.journal.claim(cfg.authorityId);
  const tampered=JSON.parse(f.admission.raw());tampered.revision=1;tampered.state.leases=[];f.admission.restore(JSON.stringify(tampered));
  const r=f.restart();f.proof(true);await assert.rejects(r.checkpoint.recover());await assert.rejects(r.authority.apply(acquire));assert.ok(JSON.parse(r.journal.raw()).pending);
 }
});
test('compare-and-commit refuses intervening snapshot change; reducer executes once',async t=>{
 const f=fixture(t);let calls=0;
 const j:PreparedJournal={...f.checkpoint.journal,async prepare(ticket,next){
  const result=await f.checkpoint.journal.prepare(ticket,next);
  const changed=JSON.parse(f.initial);changed.state.clock=101;f.admission.restore(JSON.stringify(changed));return result;
 }};
 const p=preparedAdmissionPersistence(cfg.authorityId,f.admission.store,j);
 await assert.rejects(p.transaction(tx=>{calls++;const r=JSON.parse(String(tx.read()));r.revision++;tx.write(JSON.stringify(r));}));
 assert.equal(calls,1);assert.equal(JSON.parse(f.admission.raw()).revision,0);assert.ok(JSON.parse(f.journal.raw()).pending.successor);
});
test('sequence rejects reused ticket ID and unprepared, repeated or wrong successor advancement',async t=>{
 const f=fixture(t),j=f.checkpoint.journal,t1=await j.claim(cfg.authorityId);
 const next={...t1.head,revision:1,digest:'a'.repeat(64)};
 await assert.rejects(j.advance(t1,next));f.proof(true);assert.equal(await f.checkpoint.recover(),'unchanged');
 const t2=await j.claim(cfg.authorityId);assert.equal(t2.ticketId,t1.ticketId);assert.ok(t2.sequence>t1.sequence);
 await assert.rejects(j.prepare(t1,next));assert.equal(await j.prepare(t2,next),true);
 await assert.rejects(j.prepare(t2,next));await assert.rejects(j.advance(t2,{...next,digest:'b'.repeat(64)}));await assert.rejects(j.advance(t1,next));
 assert.ok(JSON.parse(f.journal.raw()).pending);
});
test('recovery evidence invalidated by changed pending record; lost advance never returns grant',async t=>{
 const f=fixture(t),j=f.checkpoint.journal,first=await j.claim(cfg.authorityId);
 f.proof(true);let enter!:()=>void,release!:()=>void;const entered=new Promise<void>(r=>{enter=r;}),hold=new Promise<void>(r=>{release=r;});f.holdProof(async()=>{enter();await hold;});
 const p=f.checkpoint.recover();await entered;
 try{await j.prepare(first,{...first.head,revision:1,digest:'c'.repeat(64)});}finally{release();}
 await assert.rejects(p);assert.ok(JSON.parse(f.journal.raw()).pending.successor);
 const other=fixture(t);other.journal.fault('after',2);await assert.rejects(other.authority.apply(acquire));
 const r=other.restart();assert.equal(JSON.parse(r.journal.raw()).pending,null);assert.equal((await r.authority.apply(acquire)).code,'conflict');
});
