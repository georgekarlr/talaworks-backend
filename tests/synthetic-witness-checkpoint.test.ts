import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createAdmissionAuthority,initialAdmissionRecord,type AdmissionPersistence} from '../src/workers/distributed-admission-authority.ts';
import {admissionCheckpoint} from '../src/workers/admission-checkpoint.ts';
import {createPreparedCheckpointJournal,initialPreparedJournal} from '../src/workers/prepared-admission-journal.ts';
import {preparedAdmissionPersistence} from '../src/workers/prepared-admission-persistence.ts';
import {createExecutionLedger,initialExecutionLedger,type ExecutionScope} from '../src/workers/execution-recovery-ledger.ts';
import {createRecoveryWitness,initialRecoveryWitness,recoveryWitnessVector} from '../src/workers/monotonic-recovery-witness.ts';
import {inspectSyntheticCheckpoint,planSyntheticQuarantine,type RecoveryCheckpointBytes} from '../src/workers/synthetic-witness-checkpoint.ts';
import {createSyntheticCheckpointApplication} from '../src/workers/synthetic-checkpoint-application.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const identity={authorityId:uid(100),epoch:3},policy={storageLimit:1,cleanupLimit:1,leaseMs:1000},config={...identity,policy};
const h='a'.repeat(64),transitionId=uid(9),barrierId=uid(10);
async function fixture(t:TestContext){
 const dir=mkdtempSync(join(tmpdir(),'tw-real-checkpoint-')),dbs=new Set<DatabaseSync>();
 function open(name:string,seed?:string){
  const db=new DatabaseSync(join(dir,name+'.sqlite'));dbs.add(db);db.exec('PRAGMA busy_timeout=2000; PRAGMA synchronous=FULL;');
  if(seed!==undefined){db.exec('PRAGMA journal_mode=WAL; CREATE TABLE state (id INTEGER PRIMARY KEY CHECK(id=1), value TEXT NOT NULL);');db.prepare('INSERT INTO state VALUES(1,?)').run(seed);}
  const raw=()=>db.prepare('SELECT value FROM state WHERE id=1').get()?.value as string;
  const write=(v:string)=>{assert.equal(db.prepare('UPDATE state SET value=? WHERE id=1').run(v).changes,1);};
  let lost=false;
  const store:AdmissionPersistence={async transaction(work){
   db.exec('BEGIN IMMEDIATE');let committed=false;
   try{work({read:raw,write});db.exec('COMMIT');committed=true;if(lost){lost=false;throw Error('lost acknowledgment');}}
   finally{if(!committed)db.exec('ROLLBACK');}
  }};
  return {raw,store,lose:()=>{lost=true;},close(){if(dbs.delete(db))db.close();}};
 }
 t.after(()=>{for(const db of dbs)db.close();rmSync(dir,{recursive:true,force:true});});
 const initial=initialAdmissionRecord({authorityId:identity.authorityId,policy},100);
 const a=open('admission',initial),j=open('journal',initialPreparedJournal(admissionCheckpoint(initial,identity.authorityId))),e=open('execution',initialExecutionLedger(identity.authorityId,identity.epoch,100));
 const journal=createPreparedCheckpointJournal(identity.authorityId,j.store,async()=>{throw Error('no recovery');},()=>uid(20));
 const authority=createAdmissionAuthority({authorityId:identity.authorityId,policy},preparedAdmissionPersistence(identity.authorityId,a.store,journal.journal),()=>100,async()=>false);
 const grant=await authority.apply({type:'acquire',leaseId:uid(1),principalId:uid(2),sessionId:uid(3),kind:'write'});assert.equal(grant.code,'granted');
 const {phase,expiresAt,...ref}=grant.lease!;
 assert.equal((await authority.apply({type:'begin',...ref})).code,'begun');
 const scope:ExecutionScope={...identity,...ref,expiresAt,method:'POST',path:'/api/v1/data-submissions/'+uid(4)+'/attachment-reservations/'+uid(5)+'/transfer',manifestDigest:h,intentDigest:h};
 const ledger=createExecutionLedger(identity.authorityId,identity.epoch,e.store,()=>100,async()=>{throw Error('no recovery');});
 await ledger.apply({type:'register',scope});await ledger.apply({type:'start',scope,sequence:1,intentDigest:h});
 const read=():RecoveryCheckpointBytes=>({admission:a.raw(),journal:j.raw(),execution:e.raw()});
 const original=read();let w=open('witness',initialRecoveryWitness(identity,inspectSyntheticCheckpoint(config,original).vector));
 const put=async(k:keyof RecoveryCheckpointBytes,value:string)=>{const p={admission:a,journal:j,execution:e}[k];await p.store.transaction(tx=>{tx.read();tx.write(value);});};
 const restore=async(s:RecoveryCheckpointBytes)=>{for(const k of ['admission','journal','execution'] as const)await put(k,s[k]);};
 return {read,original,put,restore,stores:{admission:a.store,journal:j.store,execution:e.store},get port(){return w;},get witness(){return createRecoveryWitness(identity,w.store);},restart(){w.close();w=open('witness');return createRecoveryWitness(identity,w.store);}};
}
test('real prepared and ledger reducers plan deterministic freeze; joint restore is denied',async t=>{
 const f=await fixture(t),w=f.witness,old=(await w.inspect()).head;
 const plan=await planSyntheticQuarantine(config,f.read(),transitionId,barrierId,101);
 assert.deepEqual(await planSyntheticQuarantine(config,f.read(),transitionId,barrierId,101),plan);
 assert.deepEqual(f.read(),f.original);
 assert.equal((await w.compare(old,plan.before)).code,'matched-not-dispatchable');
 const ticket=await w.prepare(old,plan.before,plan.after,plan.transitionId);
 await assert.rejects(w.compare(old,inspectSyntheticCheckpoint(config,f.read()).vector));
 await f.restore(plan.successor);
 const next=inspectSyntheticCheckpoint(config,f.read());
 assert.equal(next.phase,'quarantined-frozen');assert.equal(next.lease.phase,'quarantined');
 assert.equal(next.ledger.calls[0].state,'outstanding');assert.equal(next.ledger.barrier?.proofDigest,null);
 const current=(await w.advance(ticket,next.vector)).head;assert.equal(current.sequence,1);
 await f.restore(f.original);
 const reopened=f.restart();
 // All three old stores still validate as coherent. The independent head
 // must nevertheless reject them, even when the caller supplies the latest head.
 const restored=inspectSyntheticCheckpoint(config,f.read());assert.equal(restored.phase,'active');
 await assert.rejects(reopened.compare(old,restored.vector));await assert.rejects(reopened.compare(current,restored.vector));
 await assert.rejects(reopened.prepare(old,restored.vector,plan.after,transitionId));
 await f.restore(plan.successor);assert.equal((await reopened.compare(current,inspectSyntheticCheckpoint(config,f.read()).vector)).code,'matched-not-dispatchable');
});
test('mixed checkpoints and tampered semantic state fail even before witness comparison',async t=>{
 const f=await fixture(t),p=await planSyntheticQuarantine(config,f.read(),transitionId,barrierId,101);
 for(const k of ['admission','journal','execution'] as const){
  assert.throws(()=>inspectSyntheticCheckpoint(config,{...f.original,[k]:p.successor[k]}));
 }
 const a=JSON.parse(f.original.admission);a.state.leases[0].fence=99;
 const raw=JSON.stringify(a);
 const journal=JSON.parse(f.original.journal);journal.head=admissionCheckpoint(raw,identity.authorityId);
 assert.throws(()=>inspectSyntheticCheckpoint(config,{...f.original,admission:raw,journal:JSON.stringify(journal)}));
 const e=JSON.parse(f.original.execution);e.scope.sessionId=uid(99);
 assert.throws(()=>inspectSyntheticCheckpoint(config,{...f.original,execution:JSON.stringify(e)}));
 const pending=JSON.parse(f.original.journal);pending.pending={};
 assert.throws(()=>inspectSyntheticCheckpoint(config,{...f.original,journal:JSON.stringify(pending)}));
 assert.throws(()=>inspectSyntheticCheckpoint({...config,epoch:4},f.original));
 await assert.rejects(planSyntheticQuarantine(config,p.successor,transitionId,barrierId,101));
});
test('lost witness prepare acknowledgment blocks mixed durable writes until exact prepared successor',async t=>{
 const f=await fixture(t),w=f.witness,old=(await w.inspect()).head,p=await planSyntheticQuarantine(config,f.read(),transitionId,barrierId,101);
 f.port.lose();await assert.rejects(w.prepare(old,p.before,p.after,transitionId));
 let b=f.restart();const pending=(await b.inspect()).pending!;
 assert.deepEqual(pending.successor.vector,p.after);
 await f.put('admission',p.successor.admission);
 assert.throws(()=>inspectSyntheticCheckpoint(config,f.read()));
 await assert.rejects(b.advance(pending,recoveryWitnessVector(f.read())));
 await assert.rejects(b.prepare(old,p.before,p.after,transitionId));
 await f.put('journal',p.successor.journal);assert.throws(()=>inspectSyntheticCheckpoint(config,f.read()));
 await f.put('execution',p.successor.execution);const actual=inspectSyntheticCheckpoint(config,f.read());
 f.port.lose();await assert.rejects(b.advance(pending,actual.vector));
 b=f.restart();const state=await b.inspect();assert.equal(state.pending,null);assert.deepEqual(state.head,pending.successor);
 await assert.rejects(b.advance(pending,actual.vector));assert.equal((await b.compare(state.head,actual.vector)).code,'matched-not-dispatchable');
});
test('witness can only detect restores outside its own persistence domain',async t=>{
 const f=await fixture(t),w=f.witness,head=(await w.inspect()).head,raw=f.port.raw();
 const p=await planSyntheticQuarantine(config,f.read(),transitionId,barrierId,101);
 const ticket=await w.prepare(head,p.before,p.after,transitionId);await f.restore(p.successor);await w.advance(ticket,inspectSyntheticCheckpoint(config,f.read()).vector);
 await f.restore(f.original);await assert.rejects(w.compare(head,inspectSyntheticCheckpoint(config,f.read()).vector));
 // Explicit limitation test: restoring the witness too defeats this local
 // construction; independent protection is a mandatory hosted gate.
 await f.port.store.transaction(tx=>{tx.read();tx.write(raw);});
 assert.equal((await w.compare(head,inspectSyntheticCheckpoint(config,f.read()).vector)).code,'matched-not-dispatchable');
});

test('guarded application derives and commits exact freeze-first successor',async t=>{
 const f=await fixture(t),w=f.witness,head=(await w.inspect()).head;
 const p=await planSyntheticQuarantine(config,f.original,transitionId,barrierId,101),writes:string[]=[];
 const wrap=(key:keyof RecoveryCheckpointBytes):AdmissionPersistence=>({async transaction(work){
  await f.stores[key].transaction(tx=>work({read:tx.read,write(v){if(v!==f.read()[key])writes.push(key);tx.write(v);}}));
 }});
 const app=createSyntheticCheckpointApplication(config,{admission:wrap('admission'),journal:wrap('journal'),execution:wrap('execution')},w);
 const result=await app.applyQuarantine(head,transitionId,barrierId,101);
 assert.equal(result.code,'quarantined-frozen-not-dispatchable');assert.deepEqual(writes,['execution','admission','journal']);
 assert.deepEqual(f.read(),p.successor);assert.equal((await w.inspect()).pending,null);
 await assert.rejects(app.applyQuarantine(head,transitionId,barrierId,101));
 await f.restore(f.original);
 await assert.rejects(createSyntheticCheckpointApplication(config,f.stores,f.restart()).applyQuarantine(head,transitionId,barrierId,101));
 assert.deepEqual(f.read(),f.original);
});
test('competing checkpoint applications cannot overwrite exact prepared successor',async t=>{
 const f=await fixture(t),w=f.witness,head=(await w.inspect()).head;
 let entered!:()=>void,release!:()=>void;
 const seen=new Promise<void>(r=>{entered=r;}),held=new Promise<void>(r=>{release=r;});
 const guarded={...w,async prepare(...args:Parameters<typeof w.prepare>){const p=await w.prepare(...args);entered();await held;return p;}};
 const a=createSyntheticCheckpointApplication(config,f.stores,guarded),b=createSyntheticCheckpointApplication(config,f.stores,w);
 const first=a.applyQuarantine(head,transitionId,barrierId,101);void first.catch(()=>{});await seen;
 try{
  await assert.rejects(a.applyQuarantine(head,uid(31),uid(32),102));
  await assert.rejects(b.applyQuarantine(head,uid(31),uid(32),102));
  assert.deepEqual(f.read(),f.original);
 }finally{release();}
 assert.equal((await first).code,'quarantined-frozen-not-dispatchable');
 assert.equal((await w.inspect()).head.sequence,1);
});
test('lost witness prepare acknowledgment prevents any checkpoint write',async t=>{
 const f=await fixture(t),w=f.witness,head=(await w.inspect()).head;
 f.port.lose();const a=createSyntheticCheckpointApplication(config,f.stores,w);
 await assert.rejects(a.applyQuarantine(head,transitionId,barrierId,101));
 assert.deepEqual(f.read(),f.original);
 const reopened=f.restart();assert.ok((await reopened.inspect()).pending);
 await assert.rejects(createSyntheticCheckpointApplication(config,f.stores,reopened).applyQuarantine(head,transitionId,barrierId,101));
 assert.deepEqual(f.read(),f.original);
});
test('lost per-store commit acknowledgment leaves exact prefix and witness pending',async t=>{
 for(const domain of ['execution','admission','journal'] as const){
  const f=await fixture(t),w=f.witness,head=(await w.inspect()).head;
  const plan=await planSyntheticQuarantine(config,f.original,transitionId,barrierId,101);
  const stores={...f.stores,[domain]:{async transaction(work:Parameters<AdmissionPersistence['transaction']>[0]){
   let changed=false;
   await f.stores[domain].transaction(tx=>work({read:tx.read,write(v){changed=v!==f.read()[domain];tx.write(v);}}));
   if(changed)throw Error('lost domain commit acknowledgment');
  }}};
  const a=createSyntheticCheckpointApplication(config,stores,w);
  await assert.rejects(a.applyQuarantine(head,transitionId,barrierId,101));
  const order=['execution','admission','journal'] as const,expected={...f.original};
  for(const k of order.slice(0,order.indexOf(domain)+1))expected[k]=plan.successor[k];
  assert.deepEqual(f.read(),expected);
  const reopened=f.restart(),state=await reopened.inspect();assert.deepEqual(state.pending?.successor.vector,plan.after);
  await assert.rejects(createSyntheticCheckpointApplication(config,f.stores,reopened).applyQuarantine(head,transitionId,barrierId,101));
  await assert.rejects(reopened.compare(head,recoveryWitnessVector(f.read())));assert.deepEqual(f.read(),expected);
 }
});
test('intervening changed bytes are not overwritten; witness remains pending',async t=>{
 const f=await fixture(t),w=f.witness,head=(await w.inspect()).head;
 const tampered=f.original.admission+' ';
 const port={...w,async prepare(...args:Parameters<typeof w.prepare>){const p=await w.prepare(...args);await f.put('admission',tampered);return p;}};
 await assert.rejects(createSyntheticCheckpointApplication(config,f.stores,port).applyQuarantine(head,transitionId,barrierId,101));
 assert.equal(f.read().admission,tampered);assert.equal(f.read().execution,f.original.execution);assert.ok((await w.inspect()).pending);
});
test('lost witness advance acknowledgment retains fully committed successor without reapplication',async t=>{
 const f=await fixture(t),w=f.witness,head=(await w.inspect()).head;
 const p=await planSyntheticQuarantine(config,f.original,transitionId,barrierId,101);
 const port={...w,async advance(...args:Parameters<typeof w.advance>){f.port.lose();return w.advance(...args);}};
 await assert.rejects(createSyntheticCheckpointApplication(config,f.stores,port).applyQuarantine(head,transitionId,barrierId,101));
 assert.deepEqual(f.read(),p.successor);const reopened=f.restart(),state=await reopened.inspect();
 assert.equal(state.pending,null);assert.equal(state.head.sequence,1);
 assert.equal((await reopened.compare(state.head,inspectSyntheticCheckpoint(config,f.read()).vector)).code,'matched-not-dispatchable');
 await assert.rejects(createSyntheticCheckpointApplication(config,f.stores,reopened).applyQuarantine(head,transitionId,barrierId,101));
 assert.deepEqual(f.read(),p.successor);
});
