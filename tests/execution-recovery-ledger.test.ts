import test from 'node:test';
import assert from 'node:assert/strict';
import {createExecutionLedger,initialExecutionLedger,type ExecutionScope,type RecoveryVerifier} from '../src/workers/execution-recovery-ledger.ts';
import type {AdmissionPersistence} from '../src/workers/distributed-admission-authority.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const id=uid(1),epoch=3,barrier=uid(9),h='a'.repeat(64),j='b'.repeat(64);
const ref:ExecutionScope={authorityId:id,epoch,leaseId:uid(2),fence:5,principalId:uid(3),sessionId:uid(4),kind:'write',method:'POST',path:'/api/v1/data-submissions/'+uid(5)+'/attachment-reservations/'+uid(6)+'/transfer',manifestDigest:h,intentDigest:j,expiresAt:200};
const register={type:'register' as const,scope:ref};
const start=(sequence=1)=>({type:'start' as const,scope:ref,sequence,intentDigest:h});
const observe=(outcome:'acknowledged'|'unknown'='acknowledged')=>({type:'observe' as const,scope:ref,sequence:1,intentDigest:h,outcome,resultDigest:outcome==='acknowledged'?j:null});
const freeze={type:'freeze' as const,scope:ref,barrierId:barrier};
const valid:RecoveryVerifier=async(s,head)=>({authorityId:id,epoch,barrierId:s.barrier!.id,snapshotDigest:head,proofDigest:j});
function fixture(verify:RecoveryVerifier=valid){
 let raw:unknown=initialExecutionLedger(id,epoch,100),now=100,fault:'before'|'after'|null=null;
 const store:AdmissionPersistence={async transaction(fn){
  let value:string|undefined;fn({read:()=>raw,write:v=>{value=v;}});
  assert.equal(typeof value,'string');const f=fault;fault=null;
  if(f==='before')throw Error('rollback');raw=value;
  if(f==='after')throw Error('lost acknowledgment');
 }};
 const make=()=>createExecutionLedger(id,epoch,store,()=>now,verify);
 return {ledger:make(),make,store,set time(n:number){now=n;},set fault(v:'before'|'after'|null){fault=v;},get raw(){return raw;},set raw(v:unknown){raw=v;}};
}
test('exact route and scope, serialized sequential intents, replay and unknown outcome denied',async()=>{
 const f=fixture(),l=f.ledger;await l.apply(register);
 for(const patch of [{fence:6},{epoch:4},{principalId:uid(8)},{sessionId:uid(8)},{kind:'read' as const},{intentDigest:h},{manifestDigest:j},{path:ref.path+'?x=1'}]){
  await assert.rejects(l.apply({...start(),scope:{...ref,...patch}}));
 }
 await l.apply(start());await assert.rejects(l.apply(start()));await assert.rejects(l.apply(start(2)));
 await assert.rejects(l.apply({...observe(),intentDigest:j}));
 await l.apply(observe());await assert.rejects(l.apply(observe()));await l.apply(start(2));
 await l.apply({...observe('unknown'),sequence:2});await assert.rejects(l.apply(start(3)));
 const s=await l.inspect();assert.equal(s.calls[1].state,'unknown');assert.ok(Object.isFrozen(s.calls[0]));
});
test('lost grant and rollback are not automatically retried; stored intent survives reopen',async()=>{
 const f=fixture();await f.ledger.apply(register);
 f.fault='before';await assert.rejects(f.ledger.apply(start()));assert.equal((await f.make().inspect()).calls.length,0);
 f.fault='after';await assert.rejects(f.ledger.apply(start()));const l=f.make();
 assert.equal((await l.inspect()).calls[0].state,'outstanding');await assert.rejects(l.apply(start()));await assert.rejects(l.apply(start(2)));
});
test('nonexpiring global freeze blocks new intent and duplicate registration; exact proof retained without release',async()=>{
 const f=fixture();await f.ledger.apply(register);await f.ledger.apply(start());await f.ledger.apply(freeze);
 f.time=100000;const l=f.make();await assert.rejects(l.apply(start(2)));await assert.rejects(l.apply(register));await assert.rejects(l.apply(freeze));
 await assert.rejects(l.certify(uid(99)));await l.certify(barrier);
 assert.equal((await l.inspect()).barrier?.proofDigest,j);await assert.rejects(l.certify(barrier));
 await assert.rejects(l.apply(start(2)));assert.equal(Object.hasOwn(l,'release'),false);
 // A subsequently observed acknowledgment invalidates the prior proof;
 // it still cannot reopen the barrier.
 await l.apply(observe());assert.equal((await l.inspect()).barrier?.proofDigest,null);await assert.rejects(l.apply(start(2)));
});
test('proof race and concurrent certification reject stale snapshot',async()=>{
 let release!:()=>void,entered!:()=>void;const waiting=new Promise<void>(r=>{release=r;}),seen=new Promise<void>(r=>{entered=r;});
 const f=fixture(async(s,head)=>{entered();await waiting;return valid(s,head);});
 const l=f.ledger;await l.apply(register);await l.apply(start());await l.apply(freeze);
 const proof=l.certify(barrier);void proof.catch(()=>{});await seen;await l.apply(observe());release();await assert.rejects(proof);
 assert.equal((await l.inspect()).barrier?.proofDigest,null);
 const both=await Promise.allSettled([l.certify(barrier),l.certify(barrier)]);
 assert.equal(both.filter(x=>x.status==='fulfilled').length,1);assert.equal((await l.inspect()).barrier?.proofDigest,j);
});
test('verifier mismatch and lost certification acknowledgment remain closed',async()=>{
 const f=fixture(async(s,head)=>({...await valid(s,head),snapshotDigest:h}));
 await f.ledger.apply(register);await f.ledger.apply(freeze);await assert.rejects(f.ledger.certify(barrier));assert.equal((await f.ledger.inspect()).barrier?.proofDigest,null);
 let g:ReturnType<typeof fixture>;g=fixture(async(s,head)=>{g.fault='after';return valid(s,head);});
 await g.ledger.apply(register);await g.ledger.apply(freeze);await assert.rejects(g.ledger.certify(barrier));
 assert.equal((await g.make().inspect()).barrier?.proofDigest,j);await assert.rejects(g.make().apply(start()));await assert.rejects(g.make().certify(barrier));
});
test('malformed, noncanonical, oversized or wrong epoch records and expired intent fail closed',async()=>{
 const f=fixture();f.time=200;await assert.rejects(f.ledger.apply(register));f.time=100;await f.ledger.apply(register);f.time=99;await assert.rejects(f.ledger.apply(start()));
 const raw=f.raw as string;
 for(const bad of [null,raw+' ',raw.replace('"epoch":3','"epoch":4'),raw.replace('"version":1','"version":1,"version":1'),'x'.repeat(32769)]){
  f.raw=bad;await assert.rejects(f.make().inspect());
 }
 f.raw=raw;const wrong=createExecutionLedger(id,4,f.store,()=>100,valid);await assert.rejects(wrong.inspect());
 const g=fixture();await assert.rejects(g.ledger.apply({...register,scope:{...ref,kind:'cleanup'}}));
 await g.ledger.apply({...register,scope:{...ref,kind:'cleanup',method:null,path:null}});
});

test('sealed recovery evidence requires certified nonempty acknowledged ledger and stays stable',async()=>{
 const f=fixture(),l=f.ledger;await l.apply(register);await l.apply(start());await l.apply(freeze);await l.certify(barrier);
 await assert.rejects(l.readSealed());await l.apply(observe());await assert.rejects(l.readSealed());await l.certify(barrier);
 const sealed=await l.readSealed();assert.ok(Object.isFrozen(sealed));assert.ok(Object.isFrozen(sealed.scope));
 assert.equal(sealed.proofDigest,j);assert.equal(sealed.barrierId,barrier);assert.equal(sealed.snapshotDigest.length,64);
 for(const c of [register,start(2),observe(),freeze])await assert.rejects(l.apply(c));
 await assert.rejects(l.certify(barrier));f.time=100000;assert.deepEqual(await f.make().readSealed(),sealed);
 const empty=fixture();await empty.ledger.apply(register);await empty.ledger.apply(freeze);await empty.ledger.certify(barrier);await assert.rejects(empty.ledger.readSealed());
});
