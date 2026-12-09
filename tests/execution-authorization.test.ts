import test from 'node:test';
import assert from 'node:assert/strict';
import {createAdmissionAuthority,initialAdmissionRecord,type AdmissionPersistence} from '../src/workers/distributed-admission-authority.ts';
import {admissionCheckpoint} from '../src/workers/admission-checkpoint.ts';
import {createPreparedCheckpointJournal,initialPreparedJournal} from '../src/workers/prepared-admission-journal.ts';
import {preparedAdmissionPersistence} from '../src/workers/prepared-admission-persistence.ts';
import {createExecutionLedger,initialExecutionLedger,type ExecutionScope} from '../src/workers/execution-recovery-ledger.ts';
import {createExecutionAuthorization} from '../src/workers/execution-authorization.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const config={authorityId:uid(100),policy:{storageLimit:1,cleanupLimit:1,leaseMs:1000}},identity={authorityId:config.authorityId,epoch:3},h='a'.repeat(64);
function cell(seed:string){
 let raw=seed,fault=false;
 const store:AdmissionPersistence={async transaction(work){let next:string|undefined;work({read:()=>raw,write:v=>{next=v;}});assert.equal(typeof next,'string');raw=next!;if(fault){fault=false;throw Error('lost ack');}}};
 return {store,get raw(){return raw;},lose(){fault=true;}};
}
async function fixture(){
 let now=100,epoch=3;
 const a=cell(initialAdmissionRecord(config,now)),j=cell(initialPreparedJournal(admissionCheckpoint(a.raw,config.authorityId))),e=cell(initialExecutionLedger(config.authorityId,3,now));
 const journal=createPreparedCheckpointJournal(config.authorityId,j.store,async()=>{throw Error('no recovery');});
 const authority=createAdmissionAuthority(config,preparedAdmissionPersistence(config.authorityId,a.store,journal.journal),()=>now,async()=>false);
 const ledger=createExecutionLedger(config.authorityId,3,e.store,()=>now,async()=>{throw Error('no recovery');});
 const reservation=(await authority.apply({type:'acquire',leaseId:uid(1),principalId:uid(2),sessionId:uid(3),kind:'write'})).lease!;
 const {phase,expiresAt,...ref}=reservation;
 const s:ExecutionScope={...ref,expiresAt,...identity,method:'POST',path:'/api/v1/data-submissions/'+uid(4)+'/attachment-reservations/'+uid(5)+'/transfer',manifestDigest:h,intentDigest:h};
 const witness=async()=>({...identity,epoch});
 const make=(port=ledger,observe=authority)=>createExecutionAuthorization(identity,observe,port,witness,()=>now);
 return {authority,ledger,journal,s,ref,reservation,e,make,set time(n:number){now=n;},set epoch(n:number){epoch=n;},async begin(){return authority.apply({type:'begin',...ref});}};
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
