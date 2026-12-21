import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createRecoveryWitness,initialRecoveryWitness,recoveryWitnessVector} from '../src/workers/monotonic-recovery-witness.ts';
import type {AdmissionPersistence} from '../src/workers/distributed-admission-authority.ts';
import {createRecoveryAnchor,initialRecoveryAnchor,createAnchoredRecoveryWitness} from '../src/workers/recovery-witness-anchor.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const id={authorityId:uid(100),epoch:3};
const snapshots=(n:number)=>({admission:JSON.stringify({revision:n,leases:[]}),journal:JSON.stringify({revision:n,pending:null}),execution:JSON.stringify({revision:n,frozen:true})});
const v0=recoveryWitnessVector(snapshots(0)),v1=recoveryWitnessVector(snapshots(1)),v2=recoveryWitnessVector(snapshots(2));
function fixture(t:TestContext){
 const dir=mkdtempSync(join(tmpdir(),'tw-witness-')),dbs=new Set<DatabaseSync>();
 function open(name:string,seed?:string){
  const db=new DatabaseSync(join(dir,name+'.sqlite'));dbs.add(db);
  db.exec('PRAGMA busy_timeout=2000; PRAGMA synchronous=FULL;');
  if(seed!==undefined){db.exec('PRAGMA journal_mode=WAL; CREATE TABLE state (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL);');db.prepare('INSERT INTO state VALUES(1,?)').run(seed);}
  let fault:'before'|'after'|null=null;
  const raw=()=>db.prepare('SELECT value FROM state WHERE id=1').get()?.value as string;
  const restore=(s:string)=>{assert.equal(db.prepare('UPDATE state SET value=? WHERE id=1').run(s).changes,1);};
  const store:AdmissionPersistence={async transaction(work){
   db.exec('BEGIN IMMEDIATE');let committed=false;
   const f=fault;fault=null;
   try{work({read:raw,write:restore});if(f==='before')throw Error('rollback');db.exec('COMMIT');committed=true;if(f==='after')throw Error('lost acknowledgment');}
   finally{if(!committed)db.exec('ROLLBACK');}
  }};
  return {store,raw,restore,lose:(f:'before'|'after')=>{fault=f;},remove:()=>db.exec('DELETE FROM state'),close(){if(dbs.delete(db))db.close();}};
 }
 let w=open('witness',initialRecoveryWitness(id,v0));
 let anchor=open('anchor',initialRecoveryAnchor(id,JSON.parse(w.raw()).head));
 const a=open('admission',snapshots(0).admission),j=open('journal',snapshots(0).journal),e=open('execution',snapshots(0).execution);
 const observed=()=>recoveryWitnessVector({admission:a.raw(),journal:j.raw(),execution:e.raw()});
 const restore=(n:number)=>{const s=snapshots(n);a.restore(s.admission);j.restore(s.journal);e.restore(s.execution);};
 t.after(()=>{for(const db of dbs)db.close();rmSync(dir,{recursive:true,force:true});});
 return {get port(){return w;},get anchorPort(){return anchor;},get anchor(){return createRecoveryAnchor(id,anchor.store);},get anchored(){return createAnchoredRecoveryWitness(id,createRecoveryWitness(id,w.store),createRecoveryAnchor(id,anchor.store));},reopenAnchor(){anchor.close();anchor=open('anchor');return createRecoveryAnchor(id,anchor.store);},get witness(){return createRecoveryWitness(id,w.store);},other:()=>createRecoveryWitness(id,open('witness').store),observed,restore, restart(){w.close();w=open('witness');return createRecoveryWitness(id,w.store);}};
}
test('independent witness rejects consistent coordinated restore and same sequence branch',async t=>{
 const f=fixture(t),w=f.witness,old=(await w.inspect()).head;
 assert.equal((await w.compare(old,f.observed())).code,'matched-not-dispatchable');
 const pending=await w.prepare(old,f.observed(),v1,uid(1));
 await assert.rejects(w.compare(old,f.observed()));
 await assert.rejects(w.advance(pending,f.observed()));
 f.restore(1);const current=(await w.advance(pending,f.observed())).head;
 assert.equal(current.sequence,1);assert.equal((await w.compare(current,f.observed())).head.sequence,1);
 f.restore(0);const reopened=f.restart();
 await assert.rejects(reopened.compare(old,f.observed()));await assert.rejects(reopened.compare(current,f.observed()));
 await assert.rejects(reopened.prepare(old,f.observed(),v2,uid(2)));
 f.restore(1);await assert.rejects(reopened.compare({...current,vector:v2},f.observed()));
 assert.deepEqual((await reopened.inspect()).head,current);
});
test('concurrent prepares, stale tickets and exact successor comparison',async t=>{
 const f=fixture(t),w=f.witness,b=f.other(),h=(await w.inspect()).head;
 const result=await Promise.allSettled([w.prepare(h,v0,v1,uid(1)),b.prepare(h,v0,v2,uid(2))]);
 const good=result.filter(x=>x.status==='fulfilled');assert.equal(good.length,1);
 const p=(await w.inspect()).pending!;
 await assert.rejects(b.advance({...p,successor:{...p.successor,transitionId:uid(99)}},p.successor.vector));
 await assert.rejects(b.advance(p,p.successor.vector===v1?v2:v0)); // either stale vector
 const next=(await w.advance(p,p.successor.vector)).head;
 await assert.rejects(b.advance(p,p.successor.vector));
 const newer=await b.prepare(next,next.vector,v0,uid(1)); // distinct sequence even if ID reused
 await assert.rejects(w.advance(p,p.successor.vector));assert.equal(newer.successor.sequence,2);
});
test('lost prepare and advance acknowledgment preserve exact durable state across reopen',async t=>{
 const f=fixture(t),w=f.witness,h=(await w.inspect()).head;
 f.port.lose('before');await assert.rejects(w.prepare(h,v0,v1,uid(1)));assert.equal((await w.inspect()).pending,null);
 f.port.lose('after');await assert.rejects(w.prepare(h,v0,v1,uid(1)));
 const b=f.restart(),p=(await b.inspect()).pending!;
 await assert.rejects(b.compare(h,v0));await assert.rejects(b.prepare(h,v0,v1,uid(1)));
 f.restore(1);f.port.lose('before');await assert.rejects(b.advance(p,f.observed()));assert.deepEqual((await b.inspect()).pending,p);
 f.port.lose('after');await assert.rejects(b.advance(p,f.observed()));
 const c=f.restart(),current=await c.inspect();assert.equal(current.pending,null);assert.deepEqual(current.head,p.successor);
 await assert.rejects(c.advance(p,f.observed()));assert.equal((await c.compare(current.head,f.observed())).code,'matched-not-dispatchable');
});
test('missing, corrupt, wrong epoch and wrong authority deny without initialization',async t=>{
 const f=fixture(t),w=f.witness,raw=f.port.raw();
 for(const bad of [raw+' ',raw.replace('"version":1','"version":1,"version":1'),raw.replace('"epoch":3','"epoch":4'),'x'.repeat(8193)]){
  f.port.restore(bad);await assert.rejects(w.inspect());assert.equal(f.port.raw(),bad);
 }
 f.port.restore(raw);
 await assert.rejects(createRecoveryWitness({...id,epoch:4},f.port.store).inspect());
 await assert.rejects(createRecoveryWitness({...id,authorityId:uid(99)},f.port.store).inspect());
 f.port.remove();await assert.rejects(w.inspect());assert.equal(f.port.raw(),undefined);
});
test('snapshot vector distinguishes each domain and exact byte encoding',()=>{
 for(const key of ['admission','journal','execution'] as const)assert.notDeepEqual(recoveryWitnessVector({...snapshots(0),[key]:snapshots(0)[key]+' '}),v0);
 assert.throws(()=>recoveryWitnessVector({...snapshots(0),execution:'x'.repeat(32769)}));
 assert.throws(()=>recoveryWitnessVector({...snapshots(0),execution:''}));
});
test('port cannot report success without executing one transaction callback',async()=>{
 const w=createRecoveryWitness(id,{async transaction(){}});
 await assert.rejects(w.inspect());
 const raw=initialRecoveryWitness(id,v0),duplicate=createRecoveryWitness(id,{async transaction(work){const tx={read:()=>raw,write:()=>{}};work(tx);work(tx);}});
 await assert.rejects(duplicate.inspect());
});

test('independent anchor detects witness plus coordinated operational restore',async t=>{
 const f=fixture(t),a=f.anchored,old=(await a.inspect()).head,raw=f.port.raw();
 const p=await a.prepare(old,f.observed(),v1,uid(1));
 assert.deepEqual((await f.anchor.inspect()).pending,p);
 f.restore(1);const current=(await a.advance(p,f.observed())).head;
 assert.equal(current.sequence,1);
 assert.equal((await a.compare(current,f.observed())).code,'matched-not-dispatchable');
 const committed=f.port.raw();
 f.restore(0);f.port.restore(raw);f.restart();f.reopenAnchor();
 // Raw witness accepts the coordinated restore, but the anchored
 // comparison denies it. No changes or automatic repair.
 assert.equal((await f.witness.compare(old,f.observed())).code,'matched-not-dispatchable');
 await assert.rejects(f.anchored.compare(old,f.observed()));
 await assert.rejects(f.anchored.prepare(old,v0,v2,uid(2)));
 assert.equal(f.port.raw(),raw);assert.deepEqual((await f.anchor.inspect()).head,current);
 f.restore(1);f.port.restore(committed);assert.equal((await f.anchored.compare(current,f.observed())).code,'matched-not-dispatchable');
});
test('anchor prepare loss blocks witness writes and competing branches after restart',async t=>{
 const f=fixture(t),a=f.anchored,old=(await a.inspect()).head,raw=f.port.raw();
 // Arm the fault at the target mutation, after all preflight reads.
 // Those reads use read/write transactions with identical bytes and
 // otherwise consume a one-shot fault before prepare is reached.
 const anchor=f.anchor;
 let invoked=0;
 const port={...anchor,async prepare(...args:Parameters<typeof anchor.prepare>){
  invoked++;f.anchorPort.lose('after');return anchor.prepare(...args);
 }};
 await assert.rejects(createAnchoredRecoveryWitness(id,f.witness,port).prepare(old,v0,v1,uid(1)));
 assert.equal(invoked,1);
 assert.equal(f.port.raw(),raw);const p=(await f.reopenAnchor().inspect()).pending!;
 assert.deepEqual(p.successor.vector,v1);
 await assert.rejects(f.anchored.inspect());
 await assert.rejects(f.anchored.prepare(old,v0,v2,uid(2)));
 assert.equal(f.port.raw(),raw);assert.deepEqual((await f.anchor.inspect()).pending,p);
});
test('witness prepare loss preserves both exact pending records; no new prepare',async t=>{
 const f=fixture(t),old=(await f.anchored.inspect()).head;
 const w=f.witness,port={...w,async prepare(...args:Parameters<typeof w.prepare>){f.port.lose('after');return w.prepare(...args);}};
 await assert.rejects(createAnchoredRecoveryWitness(id,port,f.anchor).prepare(old,v0,v1,uid(1)));
 f.restart();f.reopenAnchor();
 const p=(await f.anchored.inspect()).pending!;
 assert.deepEqual((await f.anchor.inspect()).pending,p);
 await assert.rejects(f.anchored.compare(old,v0));await assert.rejects(f.anchored.prepare(old,v0,v2,uid(2)));
});
test('lost advancement acknowledgments preserve exact head or mismatched pending boundary',async t=>{
 for(const stage of ['witness','anchor'] as const){
  const f=fixture(t),a=f.anchored,old=(await a.inspect()).head,p=await a.prepare(old,v0,v1,uid(1));f.restore(1);
  const w=f.witness,anchor=f.anchor;
  const wp={...w,async advance(...args:Parameters<typeof w.advance>){if(stage==='witness')f.port.lose('after');return w.advance(...args);}};
  const ap={...anchor,async advance(...args:Parameters<typeof anchor.advance>){if(stage==='anchor')f.anchorPort.lose('after');return anchor.advance(...args);}};
  await assert.rejects(createAnchoredRecoveryWitness(id,wp,ap).advance(p,f.observed()));
  f.restart();f.reopenAnchor();
  assert.deepEqual((await f.witness.inspect()).head,p.successor);
  if(stage==='witness'){
   assert.deepEqual((await f.anchor.inspect()).pending,p);
   await assert.rejects(f.anchored.compare(p.successor,f.observed()));
  }else{
   assert.equal((await f.anchor.inspect()).pending,null);
   assert.equal((await f.anchored.compare(p.successor,f.observed())).code,'matched-not-dispatchable');
  }
  await assert.rejects(f.anchored.advance(p,f.observed()));
 }
});
test('competing anchor preparations accept at most one successor',async t=>{
 const f=fixture(t),old=(await f.anchored.inspect()).head;
 const results=await Promise.allSettled([f.anchored.prepare(old,v0,v1,uid(1)),f.anchored.prepare(old,v0,v2,uid(2))]);
 assert.equal(results.filter(x=>x.status==='fulfilled').length,1);
 const state=await f.anchored.inspect();assert.ok(state.pending);
 assert.deepEqual((await f.anchor.inspect()).pending,state.pending);
});
test('missing anchor, wrong epoch, corrupted anchor and all-domain restore limitations',async t=>{
 const f=fixture(t),old=(await f.anchored.inspect()).head,raw=f.port.raw(),araw=f.anchorPort.raw();
 const p=await f.anchored.prepare(old,v0,v1,uid(1));f.restore(1);await f.anchored.advance(p,v1);
 const committed=f.anchorPort.raw();
 f.anchorPort.restore(committed+' ');await assert.rejects(f.anchored.inspect());
 f.anchorPort.restore(committed);await assert.rejects(createRecoveryAnchor({...id,epoch:4},f.anchorPort.store).inspect());
 f.restore(0);f.port.restore(raw);await assert.rejects(f.anchored.compare(old,v0));
 // The final independent anchor is itself a trust root; restoring ALL
 // domains still defeats a purely local construction.
 f.anchorPort.restore(araw);assert.equal((await f.anchored.compare(old,v0)).code,'matched-not-dispatchable');
 f.anchorPort.remove();await assert.rejects(f.anchored.inspect());assert.equal(f.anchorPort.raw(),undefined);
});
