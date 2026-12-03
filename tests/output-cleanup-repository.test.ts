import test from 'node:test';
import assert from 'node:assert/strict';
import {createOutputCleanupCoordinator} from '../src/storage/output-cleanup-coordinator.ts';
import {runOutputCleanupOnce} from '../src/storage/byos-cleanup-worker.ts';
import {createCleanupRepository} from '../src/storage/cleanup-repository.ts';
import {reconcileAttachmentRemoval} from '../src/storage/attachment-cleanup.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
const reservationId='10000000-0000-4000-8000-000000000001',destinationId='20000000-0000-4000-8000-000000000001',cleanupKey='30000000-0000-4000-8000-000000000001',objectId='40000000-0000-4000-8000-000000000001',fingerprint='a'.repeat(64);
const binding={destinationId,fingerprint,mode:'talaworks_managed' as const},target={reservationId,destinationId,cleanupKey,objectId,generation:'generation'};
function fixture(value:unknown){
 const calls:{sql:string;params?:readonly unknown[]}[]=[];let failFinish=false;
 const pool:TransferPool={async connect(){return {async query(sql,params){calls.push({sql,params});if(sql.includes('finish_bound_output_cleanup')&&failFinish){failFinish=false;throw Error('uncertain completion');}return {rows:sql.includes('bound_output_cleanup_target')?[{value}]:[]};},release(){}};}};
 return {calls,pool,failFinish:()=>{failFinish=true;},repo:createCleanupRepository(pool,binding,'output')};
}
test('output cleanup completes only through output-specific bound functions after verified absence',async()=>{
 const f=fixture(target);
 const result=await reconcileAttachmentRemoval(reservationId,f.repo,()=>({destinationId,async removeAndVerifyAbsent(t){assert.deepEqual(t,target);return 'verified_absent';}}));
 assert.deepEqual(result,{status:'released'});
 assert.deepEqual(f.calls.find(c=>c.sql.includes('bound_output_cleanup_target'))?.params,[reservationId,destinationId,fingerprint,'talaworks_managed']);
 assert.deepEqual(f.calls.find(c=>c.sql.includes('finish_bound_output_cleanup'))?.params,[reservationId,cleanupKey,objectId,'generation',destinationId,fingerprint,'talaworks_managed']);
 assert.equal(f.calls.some(c=>c.sql.includes('bound_storage_cleanup')),false);
 assert.equal(f.calls.some(c=>/tw_identity\.(bound_output_cleanup_target|finish_bound_output_cleanup)\(/.test(c.sql)),false);
 assert.ok(f.calls.some(c=>c.sql.includes('service_bound_output_cleanup_target')));
 assert.ok(f.calls.some(c=>c.sql.includes('service_finish_bound_output_cleanup')));
});
test('unknown provider absence never releases quota',async()=>{
 const f=fixture(target);
 await assert.rejects(reconcileAttachmentRemoval(reservationId,f.repo,()=>({destinationId,async removeAndVerifyAbsent(){return 'unknown';}})));
 assert.equal(f.calls.some(c=>c.sql.includes('finish_bound_output_cleanup')),false);
});
test('unknown generation or wrong destination never reaches provider',async()=>{
 for(const wrong of [{...target,generation:null},{...target,destinationId:objectId}]){
  const f=fixture(wrong);let invoked=0;
  await assert.rejects(reconcileAttachmentRemoval(reservationId,f.repo,()=>({destinationId,async removeAndVerifyAbsent(){invoked++;return 'verified_absent';}})));
  assert.equal(invoked,0);assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');
 }
});

test('output coordinator refuses scope mismatch and malformed targets before provider operations',async()=>{
 const f=fixture(target);let invoked=0;
 const store={destinationId,async removeAndVerifyAbsent(){invoked++;return 'verified_absent' as const;}};
 assert.throws(()=>createOutputCleanupCoordinator(f.pool,binding,{...store,destinationId:objectId}));
 const run=createOutputCleanupCoordinator(f.pool,binding,store);
 await assert.rejects(run('not-a-uuid'),/OUTPUT_CLEANUP_UNCONFIRMED/);
 assert.equal(f.calls.length,0);
 for(const malformed of [{...target,generation:['generation']},{...target,filename:'unexpected'},{...target,cleanupKey:42}]){
  const g=fixture(malformed),cleanup=createOutputCleanupCoordinator(g.pool,binding,store);
  await assert.rejects(cleanup(reservationId),/OUTPUT_CLEANUP_UNCONFIRMED/);
  assert.equal(g.calls.at(-1)?.sql,'ROLLBACK');
 }
 assert.equal(invoked,0);
 await assert.rejects(f.repo.finish({...target,generation:['generation']} as unknown as typeof target));
 assert.equal(f.calls.some(c=>c.sql.includes('finish_bound_output_cleanup')),false);
});
test('provider cannot mutate exact completion target',async()=>{
 const f=fixture(target);
 const run=createOutputCleanupCoordinator(f.pool,binding,{destinationId,async removeAndVerifyAbsent(t){
  assert.ok(Object.isFrozen(t));assert.throws(()=>{t.generation='different';},TypeError);
  return 'verified_absent';
 }});
 assert.deepEqual(await run(reservationId),{status:'released'});
 assert.deepEqual(f.calls.find(c=>c.sql.includes('finish_bound_output_cleanup'))?.params,[reservationId,cleanupKey,objectId,'generation',destinationId,fingerprint,'talaworks_managed']);
});
test('uncertain completion requires a new explicit verification, never a blind retry',async()=>{
 const f=fixture(target);let verified=0;f.failFinish();
 const run=createOutputCleanupCoordinator(f.pool,binding,{destinationId,async removeAndVerifyAbsent(){verified++;return 'verified_absent';}});
 await assert.rejects(run(reservationId),/OUTPUT_CLEANUP_UNCONFIRMED/);
 assert.equal(verified,1);assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');
 assert.deepEqual(await run(reservationId),{status:'released'});
 assert.equal(verified,2);assert.equal(f.calls.filter(c=>c.sql.includes('bound_output_cleanup_target')).length,2);
 assert.equal(f.calls.filter(c=>c.sql.includes('finish_bound_output_cleanup')).length,2);
});
test('parallel cleanup and cancellation cannot complete a pending target',async()=>{
 const f=fixture(target),controller=new AbortController();let release!:()=>void,started!:()=>void;
 const entered=new Promise<void>(r=>{started=r;});const wait=new Promise<void>(r=>{release=r;});
 const run=createOutputCleanupCoordinator(f.pool,binding,{destinationId,async removeAndVerifyAbsent(){started();await wait;return 'verified_absent';}});
 const first=run(reservationId,controller.signal);await entered;
 await assert.rejects(run(reservationId),/OUTPUT_CLEANUP_UNCONFIRMED/);
 controller.abort();release();await assert.rejects(first,/OUTPUT_CLEANUP_UNCONFIRMED/);
 assert.equal(f.calls.filter(c=>c.sql.includes('bound_output_cleanup_target')).length,1);
 assert.equal(f.calls.some(c=>c.sql.includes('finish_bound_output_cleanup')),false);
});

test('output cleanup runtime requires its own explicit enabled and reviewed settings before any dependency access',async()=>{
 let poolCalls=0,httpCalls=0;
 const pool=()=>{poolCalls++;throw Error('unexpected pool');};
 const http:typeof fetch=async()=>{httpCalls++;throw Error('unexpected provider');};
 for(const env of [{},{TALAWORKS_STAFF_OUTPUT_CLEANUP_ENABLED:'true'},{TALAWORKS_STAFF_OUTPUT_CLEANUP_REVIEWED:'true'},{TALAWORKS_STAFF_OUTPUT_CLEANUP_ENABLED:'false',TALAWORKS_STAFF_OUTPUT_CLEANUP_REVIEWED:'true'}]){
  for(const mode of ['byos','talaworks_managed'] as const)await assert.rejects(runOutputCleanupOnce(env,reservationId,mode,pool,http));
 }
 assert.equal(poolCalls,0);assert.equal(httpCalls,0);
});
