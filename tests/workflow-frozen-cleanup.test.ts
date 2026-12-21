import {test} from 'node:test';
import assert from 'node:assert/strict';
import {recoverFrozenCharge,verifyFrozenCharge} from '../src/workflow/workflow-frozen-cleanup.ts';
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const job={deletionId:id(1),checkId:id(2),reservationId:id(3)};
const physical={destinationId:id(4),mode:'talaworks_managed' as const,fingerprint:'a'.repeat(64)};
const target={...job,...physical,objectId:id(5),generation:'private-1',attemptId:id(6),bytes:6};
const receipt={...job,bytes:6,state:'released'};
const fixture=()=>({
 repo:{async target():Promise<unknown>{return target;},async settle():Promise<unknown>{return receipt;}},
 binding:{...physical,store:{destinationId:id(4),async verifyAbsent():Promise<'verified_absent'|'unknown'>{return 'verified_absent';}}},
 abort:new AbortController()
});
test('frozen verifier returns only a matching minimal receipt',async()=>{
 const {repo,binding,abort}=fixture();
 assert.deepEqual(await verifyFrozenCharge(repo,binding,job,abort.signal),receipt);
 for(const extra of [{checkId:id(9)},{state:'deleted'},{bytes:1},{objectId:id(5)}]){
  repo.settle=async()=>({...receipt,...extra});
  await assert.rejects(verifyFrozenCharge(repo,binding,job,abort.signal),/UNCONFIRMED/);
 }
});
test('wrong task, unexpected fields or changed physical target cannot reach the provider',async()=>{
 let reads=0;
 const {repo,binding,abort}=fixture();
 binding.store.verifyAbsent=async()=>{reads++;return 'verified_absent';};
 for(const extra of [{deletionId:id(9)},{reservationId:id(8)},{checkId:id(9)},{generation:''},{fingerprint:'b'.repeat(64)},
  {destinationId:id(7)},{mode:'byos'},{bytes:0},{privateField:'extra'}]){
  repo.target=async()=>({...target,...extra});
  await assert.rejects(verifyFrozenCharge(repo,binding,job,abort.signal),/UNCONFIRMED/);
 }
 assert.equal(reads,0);
});
test('uncertain proof, cancellation or binding change during verification prevents settlement',async()=>{
 let writes=0;
 for(const change of ['unknown','timeout','abort','binding']){
  const {repo,binding,abort}=fixture();
  repo.settle=async()=>{writes++;return receipt;};
  binding.store.verifyAbsent=async()=>{
   if(change==='unknown')return 'unknown';
   if(change==='timeout')throw Error('private provider detail');
   if(change==='abort')abort.abort();
   if(change==='binding')binding.store.destinationId=id(8);
   return 'verified_absent';
  };
  await assert.rejects(verifyFrozenCharge(repo,binding,job,abort.signal),{message:'FROZEN_CLEANUP_UNCONFIRMED'});
 }
 assert.equal(writes,0);
});

test('restart lookup uses only the immutable job IDs and distinguishes absence from failure',async()=>{
 const {abort}=fixture();
 let calls=0;
 const repo={async lookup(q:typeof job){
  calls++;assert.ok(Object.isFrozen(q));assert.deepEqual(q,job);return receipt;
 }};
 assert.deepEqual(await recoverFrozenCharge(repo,job,abort.signal),receipt);
 assert.equal(await recoverFrozenCharge({lookup:async()=>null},job,abort.signal),null);
 await assert.rejects(recoverFrozenCharge(repo,{...job,checkId:'bad'},abort.signal),/UNCONFIRMED/);
 await assert.rejects(recoverFrozenCharge(repo,target,abort.signal),/UNCONFIRMED/);
 assert.equal(calls,1);
 for(const extra of [{checkId:id(9)},{deletionId:id(9)},{reservationId:id(9)},{bytes:-1},{state:'deleted'},{objectId:id(5)}]){
  await assert.rejects(recoverFrozenCharge({lookup:async()=>({...receipt,...extra})},job,abort.signal),/UNCONFIRMED/);
 }
 await assert.rejects(recoverFrozenCharge({lookup:async()=>{throw Error('private');}},job,abort.signal),{message:'FROZEN_CLEANUP_UNCONFIRMED'});
 await assert.rejects(recoverFrozenCharge({lookup:async()=>{abort.abort();return null;}},job,abort.signal),/UNCONFIRMED/);
});
