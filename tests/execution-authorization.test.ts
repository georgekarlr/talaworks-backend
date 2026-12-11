import test from 'node:test';
import assert from 'node:assert/strict';
import {createAdmissionAuthority,initialAdmissionRecord,type AdmissionPersistence} from '../src/workers/distributed-admission-authority.ts';
import {admissionCheckpoint} from '../src/workers/admission-checkpoint.ts';
import {createPreparedCheckpointJournal,initialPreparedJournal} from '../src/workers/prepared-admission-journal.ts';
import {preparedAdmissionPersistence} from '../src/workers/prepared-admission-persistence.ts';
import {createExecutionLedger,initialExecutionLedger,type ExecutionScope} from '../src/workers/execution-recovery-ledger.ts';
import {createExecutionAuthorization} from '../src/workers/execution-authorization.ts';
import {createSyntheticExecutionBroker} from '../src/workers/synthetic-execution-broker.ts';
import {createSyntheticRecoveryVerifier} from '../src/workers/synthetic-recovery-verifier.ts';
import type {SettlementVerifier} from '../src/workers/distributed-admission-authority.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const config={authorityId:uid(100),policy:{storageLimit:1,cleanupLimit:1,leaseMs:1000}},identity={authorityId:config.authorityId,epoch:3},h='a'.repeat(64);
function cell(seed:string){
 let raw=seed,fault=false;
 const store:AdmissionPersistence={async transaction(work){let next:string|undefined;work({read:()=>raw,write:v=>{next=v;}});assert.equal(typeof next,'string');raw=next!;if(fault){fault=false;throw Error('lost ack');}}};
 return {store,get raw(){return raw;},lose(){fault=true;}};
}
async function fixture(proof=false){
 let now=100,epoch=3,settlement:SettlementVerifier=async()=>false,loseRelease=false;
 const a=cell(initialAdmissionRecord(config,now)),j=cell(initialPreparedJournal(admissionCheckpoint(a.raw,config.authorityId))),e=cell(initialExecutionLedger(config.authorityId,3,now));
 const journal=createPreparedCheckpointJournal(config.authorityId,j.store,async()=>{throw Error('no recovery');});
 const prepared={...journal.journal,async advance(...args:Parameters<typeof journal.journal.advance>){
  const r=await journal.journal.advance(...args);
  if(loseRelease){loseRelease=false;throw Error('lost prepared release acknowledgment');}
  return r;
 }};
 const authority=createAdmissionAuthority(config,preparedAdmissionPersistence(config.authorityId,a.store,prepared),()=>now,(c,l)=>settlement(c,l));
 const ledger=createExecutionLedger(config.authorityId,3,e.store,()=>now,async(s,snapshotDigest)=>{if(!proof)throw Error('no recovery');return {...identity,barrierId:s.barrier!.id,snapshotDigest,proofDigest:h};});
 const reservation=(await authority.apply({type:'acquire',leaseId:uid(1),principalId:uid(2),sessionId:uid(3),kind:'write'})).lease!;
 const {phase,expiresAt,...ref}=reservation;
 const s:ExecutionScope={...ref,expiresAt,...identity,method:'POST',path:'/api/v1/data-submissions/'+uid(4)+'/attachment-reservations/'+uid(5)+'/transfer',manifestDigest:h,intentDigest:h};
 const witness=async()=>({...identity,epoch});
 const make=(port=ledger,observe=authority)=>createExecutionAuthorization(identity,observe,port,witness,()=>now);
 return {authority,ledger,journal,s,ref,reservation,e,make,witness,clock:()=>now,set settlement(v:SettlementVerifier){settlement=v;},loseRelease(){loseRelease=true;},set time(n:number){now=n;},set epoch(n:number){epoch=n;},async begin(){return authority.apply({type:'begin',...ref});}};
}
test('prepared authority observation rejects reserved and stale scopes; active intent recorded without dispatch grant',async()=>{
 const f=await fixture(),b=f.make();
 await assert.rejects(b.register(f.s));assert.equal((await f.ledger.inspect()).scope,null);
 const active=(await f.begin()).lease!;
 assert.deepEqual(await f.authority.observeActive(active),active);
 for(const patch of [{fence:9},{sessionId:uid(99)},{expiresAt:999},{epoch:4}])await assert.rejects(b.register({...f.s,...patch}));
 assert.deepEqual(await b.register(f.s),{code:'recorded-not-dispatchable',revision:1});
 assert.deepEqual(await b.start(f.s,1,h),{code:'recorded-not-dispatchable',revision:2});
 await assert.rejects(b.start(f.s,1,h));
 assert.equal((await f.ledger.inspect()).calls[0].state,'outstanding');
 assert.deepEqual(Object.keys(b).sort(),['register','start']);
 assert.equal((await f.authority.inspect()).storage,1);
});
test('expiry, quarantine and changed witness reject further intents',async()=>{
 for(const drift of ['expiry','quarantine','epoch','renew'] as const){
  const f=await fixture();await f.begin();const b=f.make();await b.register(f.s);
  if(drift==='expiry')f.time=1100;
  if(drift==='quarantine')await f.authority.apply({type:'uncertain',...f.ref});
  if(drift==='epoch')f.epoch=4;
  if(drift==='renew'){f.time=101;await f.authority.apply({type:'renew',...f.ref});}
  await assert.rejects(b.start(f.s,1,h));assert.equal((await f.ledger.inspect()).calls.length,0);
 }
});
test('quarantine or epoch drift after persisted intent never reports recorded result or rolls back',async()=>{
 for(const drift of ['quarantine','epoch'] as const){
  const f=await fixture();await f.begin();await f.make().register(f.s);
  const port={...f.ledger,async apply(c:Parameters<typeof f.ledger.apply>[0]){
   const r=await f.ledger.apply(c);
   if(drift==='quarantine')await f.authority.apply({type:'uncertain',...f.ref});else f.epoch=4;
   return r;
  }};
  await assert.rejects(f.make(port).start(f.s,1,h));
  assert.equal((await f.ledger.inspect()).calls[0].state,'outstanding');
  await assert.rejects(f.make().start(f.s,1,h));
 }
});
test('concurrent freeze during postcheck denies result, keeps outstanding record',async()=>{
 const f=await fixture();await f.begin();await f.make().register(f.s);
 const port={...f.ledger,async apply(c:Parameters<typeof f.ledger.apply>[0]){
  const r=await f.ledger.apply(c);await f.ledger.apply({type:'freeze',scope:f.s,barrierId:uid(9)});return r;
 }};
 await assert.rejects(f.make(port).start(f.s,1,h));const s=await f.ledger.inspect();
 assert.equal(s.calls[0].state,'outstanding');assert.equal(s.barrier?.id,uid(9));await assert.rejects(f.make().start(f.s,2,h));
});
test('lost intent acknowledgment and pending prepared journal deny further authorization',async()=>{
 const f=await fixture();await f.begin();const b=f.make();await b.register(f.s);f.e.lose();
 await assert.rejects(b.start(f.s,1,h));assert.equal((await f.ledger.inspect()).calls[0].state,'outstanding');
 await assert.rejects(b.start(f.s,1,h));
 const g=await fixture();await g.begin();await g.make().register(g.s);
 await g.journal.journal.claim(config.authorityId);
 await assert.rejects(g.make().start(g.s,1,h));assert.equal((await g.ledger.inspect()).calls.length,0);
});
test('concurrent duplicate intent allows one durable record at most',async()=>{
 const f=await fixture();await f.begin();await f.make().register(f.s);
 const results=await Promise.allSettled([f.make().start(f.s,1,h),f.make().start(f.s,1,h)]);
 assert.ok(results.filter(r=>r.status==='fulfilled').length<=1);
 assert.ok((await f.ledger.inspect()).calls.length<=1);
 // A pending journal may deny both; no dispatch occurs either way.
});

const barrier=uid(9);
const broker=(f:Awaited<ReturnType<typeof fixture>>,effect:Parameters<typeof createSyntheticExecutionBroker>[4],authorization=f.make())=>createSyntheticExecutionBroker(f.s,authorization,f.ledger,f.clock,effect);
function deferred(){let release!:()=>void;const wait=new Promise<void>(r=>{release=r;});return {wait,release};}
test('synthetic broker persists exact sequential intent before effect, no reusable grant or restart',async()=>{
 const f=await fixture();await f.begin();let effects=0;
 const b=await broker(f,async call=>{
  effects++;const l=await f.ledger.inspect();assert.equal(l.calls.at(-1)!.state,'outstanding');assert.equal(l.calls.at(-1)!.sequence,call.sequence);assert.equal(l.calls.at(-1)!.intentDigest,call.intentDigest);return h;
 });
 assert.deepEqual(await b.exercise(h),{code:'synthetic-observed',sequence:1});
 assert.deepEqual(await b.exercise(h),{code:'synthetic-observed',sequence:2});assert.equal(effects,2);
 await assert.rejects(broker(f,async()=>{effects++;return h;}));
 assert.equal(effects,2);assert.deepEqual(Object.keys(b).sort(),['certify','exercise','freeze']);
 assert.equal((await f.authority.inspect()).storage,1);
});
test('freeze requested while authorization waits prevents delayed synthetic dispatch',async()=>{
 const f=await fixture(true);await f.begin();
 const entered=deferred(),held=deferred();let effects=0;
 const authorization=f.make();
 const b=await broker(f,async()=>{effects++;return h;},{...authorization,async start(...args){
  const result=await authorization.start(...args);entered.release();await held.wait;return result;
 }});
 const pending=b.exercise(h);void pending.catch(()=>{});await entered.wait;
 const freezing=b.freeze(barrier);void freezing.catch(()=>{});
 await assert.rejects(b.exercise(h));held.release();
 await assert.rejects(pending);assert.deepEqual(await freezing,{code:'frozen'});
 assert.equal(effects,0);const s=await f.ledger.inspect();assert.equal(s.calls[0].state,'outstanding');assert.equal(s.barrier?.id,barrier);
 await assert.rejects(b.exercise(h));await assert.rejects(broker(f,async()=>h));
});
test('freeze during held synthetic effect retains outstanding state and denies certification until observation',async()=>{
 const f=await fixture(true);await f.begin();
 const entered=deferred(),held=deferred();let effects=0;
 const b=await broker(f,async()=>{effects++;entered.release();await held.wait;return h;});
 const pending=b.exercise(h);void pending.catch(()=>{});await entered.wait;
 await assert.rejects(b.exercise(h));
 assert.deepEqual(await b.freeze(barrier),{code:'frozen'});
 assert.equal((await f.ledger.inspect()).calls[0].state,'outstanding');
 await assert.rejects(b.certify(barrier));held.release();await assert.rejects(pending);
 assert.equal((await f.ledger.inspect()).calls[0].state,'acknowledged');
 assert.deepEqual(await b.certify(barrier),{code:'certified-frozen'});await assert.rejects(b.exercise(h));assert.equal(effects,1);
 assert.equal((await f.authority.inspect()).storage,1);
});
test('lost start acknowledgment never invokes effect; lost freeze acknowledgment never reopens',async()=>{
 const f=await fixture();await f.begin();let effects=0;
 const b=await broker(f,async()=>{effects++;return h;});f.e.lose();
 await assert.rejects(b.exercise(h));assert.equal(effects,0);assert.equal((await f.ledger.inspect()).calls[0].state,'outstanding');
 f.e.lose();await assert.rejects(b.freeze(barrier));assert.equal((await f.ledger.inspect()).barrier?.id,barrier);
 await assert.rejects(b.exercise(h));await assert.rejects(b.freeze(barrier));await assert.rejects(broker(f,async()=>h));
});
test('unknown effect or lost observation acknowledgment closes owner without replay',async()=>{
 for(const fault of ['unknown','observe'] as const){
  const f=await fixture();await f.begin();let effects=0;
  const b=await broker(f,async()=>{effects++;if(fault==='unknown')throw Error('synthetic uncertain');f.e.lose();return h;});
  await assert.rejects(b.exercise(h));await assert.rejects(b.exercise(h));assert.equal(effects,1);
  assert.equal((await f.ledger.inspect()).calls[0].state,fault==='unknown'?'unknown':'acknowledged');
  await b.freeze(barrier);await assert.rejects(b.certify(barrier));assert.equal((await f.authority.inspect()).storage,1);
 }
});
test('quarantined lease or expired scope prevents synthetic initiation',async()=>{
 for(const drift of ['quarantine','expiry','epoch'] as const){
  const f=await fixture();await f.begin();let effects=0;
  const b=await broker(f,async()=>{effects++;return h;});
  if(drift==='quarantine')await f.authority.apply({type:'uncertain',...f.ref});
  if(drift==='expiry')f.time=1100;
  if(drift==='epoch')f.epoch=4;
  await assert.rejects(b.exercise(h));assert.equal(effects,0);assert.equal((await f.ledger.inspect()).calls.length,0);
 }
});

async function frozenFixture(){
 const f=await fixture(true);await f.begin();const b=await broker(f,async()=>h);
 await b.exercise(h);await b.freeze(barrier);await b.certify(barrier);
 return {f,b,reconcile:{type:'reconciled' as const,...f.ref}};
}
test('sealed exact quarantined lease release uses prepared authority; old execution remains closed',async()=>{
 const {f,b,reconcile}=await frozenFixture();let approvals=0;
 f.settlement=createSyntheticRecoveryVerifier(f.s,barrier,f.ledger,f.witness,async(e,l)=>{approvals++;assert.equal(e.proofDigest,h);assert.equal(l.phase,'quarantined');return true;});
 await assert.rejects(f.authority.settle({...reconcile,type:'settled'}));assert.equal(approvals,0);
 await f.authority.apply({type:'uncertain',...f.ref});
 assert.equal((await f.authority.settle({...reconcile,fence:99})).code,'conflict');
 const seal=await f.ledger.readSealed();
 assert.equal((await f.authority.settle(reconcile)).code,'released');assert.equal(approvals,1);
 assert.equal((await f.authority.settle(reconcile)).code,'absent');assert.equal(approvals,1);
 assert.deepEqual(await f.ledger.readSealed(),seal);
 await assert.rejects(b.exercise(h));await assert.rejects(broker(f,async()=>h));
 const next=await f.authority.apply({type:'acquire',leaseId:f.ref.leaseId,principalId:f.ref.principalId,sessionId:f.ref.sessionId,kind:f.ref.kind});
 assert.equal(next.code,'granted');assert.ok(next.lease!.fence>f.ref.fence);
 assert.equal((await f.authority.settle(reconcile)).code,'conflict');
});
test('approval denied, mismatched scope, wrong barrier and epoch drift retain quarantine',async()=>{
 const {f,reconcile}=await frozenFixture();await f.authority.apply({type:'uncertain',...f.ref});
 for(const [scope,id,approve] of [
  [f.s,barrier,async()=>false],
  [{...f.s,manifestDigest:'b'.repeat(64)},barrier,async()=>true],
  [f.s,uid(99),async()=>true],
  [f.s,barrier,async()=>{f.epoch=4;return true;}]
 ] as const){
  f.epoch=3;f.settlement=createSyntheticRecoveryVerifier(scope,id,f.ledger,f.witness,approve);
  await assert.rejects(f.authority.settle(reconcile));
  assert.deepEqual(await f.authority.inspect(),{storage:1,cleanup:0,quarantined:1});
 }
});
test('sealed proof remains immutable during held approval; concurrent release cannot free twice',async()=>{
 const {f,b,reconcile}=await frozenFixture();await f.authority.apply({type:'uncertain',...f.ref});
 const entered=deferred(),hold=deferred();const seal=await f.ledger.readSealed();
 f.settlement=createSyntheticRecoveryVerifier(f.s,barrier,f.ledger,f.witness,async()=>{entered.release();await hold.wait;return true;});
 const first=f.authority.settle(reconcile);void first.catch(()=>{});await entered.wait;
 await assert.rejects(b.exercise(h));
 await assert.rejects(f.ledger.apply({type:'observe',scope:f.s,sequence:1,intentDigest:h,outcome:'unknown',resultDigest:null}));
 await assert.rejects(f.ledger.apply({type:'start',scope:f.s,sequence:2,intentDigest:h}));
 assert.deepEqual(await f.ledger.readSealed(),seal);
 const second=f.authority.settle(reconcile);void second.catch(()=>{});
 hold.release();const results=await Promise.allSettled([first,second]);
 assert.equal(results.filter(x=>x.status==='fulfilled'&&x.value.code==='released').length,1);
 assert.deepEqual(await f.ledger.readSealed(),seal);
 // A conflicting prepared claim can retain a pending ticket. No reset.
 assert.equal(JSON.parse(f.e.raw).barrier.id,barrier);
});
test('lost prepared release acknowledgment leaves exact sealed ledger and no repeat release',async()=>{
 const {f,b,reconcile}=await frozenFixture();await f.authority.apply({type:'uncertain',...f.ref});
 const seal=await f.ledger.readSealed();
 f.settlement=createSyntheticRecoveryVerifier(f.s,barrier,f.ledger,f.witness,async()=>{f.loseRelease();return true;});
 await assert.rejects(f.authority.settle(reconcile));
 assert.deepEqual(await f.authority.inspect(),{storage:0,cleanup:0,quarantined:0});
 assert.equal((await f.authority.settle(reconcile)).code,'absent');
 assert.deepEqual(await f.ledger.readSealed(),seal);await assert.rejects(b.exercise(h));
});
test('certification of outstanding or unknown records is not sealed recovery evidence',async()=>{
 for(const outcome of ['outstanding','unknown'] as const){
  const f=await fixture(true);await f.begin();await f.make().register(f.s);await f.make().start(f.s,1,h);
  if(outcome==='unknown')await f.ledger.apply({type:'observe',scope:f.s,sequence:1,intentDigest:h,outcome:'unknown',resultDigest:null});
  await f.ledger.apply({type:'freeze',scope:f.s,barrierId:barrier});await f.ledger.certify(barrier);
  await f.authority.apply({type:'uncertain',...f.ref});
  f.settlement=createSyntheticRecoveryVerifier(f.s,barrier,f.ledger,f.witness,async()=>true);
  await assert.rejects(f.ledger.readSealed());await assert.rejects(f.authority.settle({type:'reconciled',...f.ref}));
  assert.equal((await f.authority.inspect()).quarantined,1);
 }
});
