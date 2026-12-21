import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createAdmissionAuthority,initialAdmissionRecord,type AdmissionPersistence,type AdmissionTransaction} from '../src/workers/distributed-admission-authority.ts';
import type {AdmissionLease,AdmissionCommand} from '../src/workers/distributed-storage-admission.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const config={authorityId:uid(100),policy:{storageLimit:2,cleanupLimit:1,leaseMs:1000}};
const acquire=(n:number,kind:'read'|'write'|'cleanup'='write',lease=n)=>({type:'acquire' as const,principalId:uid(n),sessionId:uid(n+100),leaseId:uid(1000+lease),kind});
const ref=(type:'begin'|'renew'|'uncertain'|'release_unused'|'settled'|'reconciled',l:AdmissionLease)=>({type,leaseId:l.leaseId,fence:l.fence,principalId:l.principalId,sessionId:l.sessionId,kind:l.kind});
function fixture(t:TestContext){
 const dir=mkdtempSync(join(tmpdir(),'tw-admission-')),path=join(dir,'state.sqlite');
 const open=()=>{const db=new DatabaseSync(path);db.exec('PRAGMA busy_timeout=2000; PRAGMA synchronous=FULL;');return db;};
 const initial=open();initial.exec('PRAGMA journal_mode=WAL; CREATE TABLE admission (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL);');
 initial.prepare('INSERT INTO admission VALUES (1, ?)').run(initialAdmissionRecord(config,100));initial.close();
 const connections=new Set<DatabaseSync>();let now=100,verified=false,checks=0,proofHook:undefined|(()=>Promise<void>);
 function connect(){
  const db=open();connections.add(db);let fault:'before'|'after'|null=null,skip=0;
  const store:AdmissionPersistence={async transaction(work){
   db.exec('BEGIN IMMEDIATE');let committed=false;
   const inject=skip===0?fault:null;if(skip>0)skip--;
   try{
    work({read:()=>db.prepare('SELECT value FROM admission WHERE id=1').get()?.value,write:(raw)=>{const result=db.prepare('UPDATE admission SET value=? WHERE id=1').run(raw);assert.equal(result.changes,1);}});
    if(inject==='before'){fault=null;throw Error('synthetic pre-commit failure');}
    db.exec('COMMIT');committed=true;
    if(inject==='after'){fault=null;throw Error('synthetic lost acknowledgment');}
   }finally{if(!committed)db.exec('ROLLBACK');}
  }};
  const authority=createAdmissionAuthority(config,store,()=>now,async()=>{checks++;await proofHook?.();return verified;});
  return {authority,store,db,fault:(value:'before'|'after',after=0)=>{fault=value;skip=after;},close(){if(connections.delete(db))db.close();}};
 }
 t.after(()=>{for(const db of connections)db.close();rmSync(dir,{recursive:true,force:true});});
 return {connect,time:(n:number)=>{now=n;},proof:(v:boolean)=>{verified=v;},checks:()=>checks,holdProof:(hook:()=>Promise<void>)=>{proofHook=hook;}};
}
test('independent connections share one transactional capacity and cleanup lane',async t=>{
 const f=fixture(t),a=f.connect(),b=f.connect();
 const results=await Promise.all([a.authority.apply(acquire(1)),b.authority.apply(acquire(2)),a.authority.apply(acquire(3))]);
 assert.deepEqual(results.map(x=>x.code),['granted','granted','denied']);
 assert.equal((await b.authority.apply(acquire(1,'read',9))).code,'denied');
 assert.equal((await b.authority.apply(acquire(4,'cleanup'))).code,'granted');
 assert.deepEqual(await a.authority.inspect(),{storage:2,cleanup:1,quarantined:0});
});
test('pre-commit failure rolls back, lost grant ack persists and restart never reissues',async t=>{
 const f=fixture(t),a=f.connect();a.fault('before');await assert.rejects(a.authority.apply(acquire(1)),/ADMISSION_AUTHORITY_UNAVAILABLE/);
 assert.deepEqual(await a.authority.inspect(),{storage:0,cleanup:0,quarantined:0});
 a.fault('after');await assert.rejects(a.authority.apply(acquire(1)),/ADMISSION_AUTHORITY_UNAVAILABLE/);a.close();
 const b=f.connect();assert.equal((await b.authority.apply(acquire(1))).code,'conflict');
 assert.equal((await b.authority.apply(acquire(1,'write',10))).code,'denied');
 assert.equal((await b.authority.apply(acquire(2))).lease!.fence,2);
 assert.equal((await b.authority.apply(acquire(3))).code,'denied');
 f.time(1100);assert.deepEqual(await b.authority.inspect(),{storage:2,cleanup:0,quarantined:2});
 assert.equal((await b.authority.apply(acquire(3))).code,'denied');
});
test('lost begin and release acknowledgments preserve fencing; settlement needs independent verifier',async t=>{
 const f=fixture(t),a=f.connect(),b=f.connect(),lease=(await a.authority.apply(acquire(1))).lease!;
 a.fault('after');await assert.rejects(a.authority.apply(ref('begin',lease)));
 assert.equal((await b.authority.apply(ref('begin',lease))).code,'invalid_phase');
 assert.equal((await b.authority.apply(ref('release_unused',lease))).code,'invalid_phase');
 await assert.rejects(b.authority.apply(ref('settled',lease)));
 await assert.rejects(b.authority.settle(ref('settled',lease)));assert.equal(f.checks(),1);
 f.proof(true);b.fault('after',1);await assert.rejects(b.authority.settle(ref('settled',lease)));b.close();
 const c=f.connect(),next=(await c.authority.apply(acquire(1))).lease!;assert.ok(next.fence>lease.fence);
 assert.equal((await c.authority.settle(ref('settled',lease))).code,'conflict');
 assert.equal((await c.authority.apply(ref('release_unused',next))).code,'released');
 assert.equal((await c.authority.apply(ref('release_unused',next))).code,'absent');
});
test('quarantine survives restart; only exact trusted reconciliation releases',async t=>{
 const f=fixture(t),a=f.connect(),l=(await a.authority.apply(acquire(1))).lease!;
 await a.authority.apply(ref('begin',l));await a.authority.apply(ref('uncertain',l));a.close();
 const b=f.connect();assert.deepEqual(await b.authority.inspect(),{storage:1,cleanup:0,quarantined:1});
 assert.equal((await b.authority.apply(acquire(1,'write',10))).code,'denied');await assert.rejects(b.authority.settle(ref('reconciled',l)));
 f.proof(true);assert.equal((await b.authority.settle({...ref('reconciled',l),sessionId:uid(99)})).code,'conflict');
 assert.equal((await b.authority.settle(ref('reconciled',l))).code,'released');
 assert.equal((await b.authority.settle(ref('reconciled',l))).code,'absent');
});
test('missing or invalid persisted state never triggers bootstrap; wrong authority and policy fail closed',async t=>{
 const f=fixture(t),a=f.connect();
 for(const v of ['invalid JSON','x'.repeat(32769),JSON.stringify({...JSON.parse(initialAdmissionRecord(config,100)),authorityId:uid(99)}),initialAdmissionRecord({...config,policy:{...config.policy,storageLimit:3}},100)]){
  a.db.prepare('UPDATE admission SET value=? WHERE id=1').run(v);
  await assert.rejects(a.authority.apply(acquire(1)),/ADMISSION_AUTHORITY_UNAVAILABLE/);
  assert.equal(a.db.prepare('SELECT value FROM admission WHERE id=1').get()!.value,v);
 }
 a.db.exec('DELETE FROM admission');await assert.rejects(a.authority.apply(acquire(1)));
 assert.equal(a.db.prepare('SELECT count(*) AS n FROM admission').get()!.n,0);
});
test('transaction port cannot return a grant without an executed committed callback; no retry on failure',async()=>{
 let calls=0;const a=createAdmissionAuthority(config,{async transaction(){calls++;throw Error('synthetic storage failure');}},()=>100,async()=>false);
 await assert.rejects(a.apply(acquire(1)));assert.equal(calls,1);
 const skipped=createAdmissionAuthority(config,{async transaction(){}},()=>100,async()=>false);
 await assert.rejects(skipped.apply(acquire(1)));
 let raw=initialAdmissionRecord(config,100);
 const duplicated=createAdmissionAuthority(config,{async transaction(work){const tx:AdmissionTransaction={read:()=>raw,write:v=>{raw=v;}};work(tx);work(tx);}},()=>100,async()=>false);
 await assert.rejects(duplicated.apply(acquire(1)));
});

test('settlement proof cannot release a lease changed while evidence was pending',async t=>{
 const f=fixture(t),a=f.connect(),b=f.connect(),l=(await a.authority.apply(acquire(1))).lease!;
 assert.equal((await a.authority.apply(ref('begin',l))).code,'begun');f.proof(true);
 let enter!:()=>void,release!:()=>void;const entered=new Promise<void>(r=>{enter=r;}),hold=new Promise<void>(r=>{release=r;});
 f.holdProof(async()=>{enter();await hold;});
 const pending=a.authority.settle(ref('settled',l));await entered;
 try{f.time(200);assert.equal((await b.authority.apply(ref('renew',l))).code,'renewed');}finally{release();}
 await assert.rejects(pending,/ADMISSION_AUTHORITY_UNAVAILABLE/);
 assert.deepEqual(await b.authority.inspect(),{storage:1,cleanup:0,quarantined:0});
 assert.equal((await a.authority.settle(ref('settled',l))).code,'released');
});
