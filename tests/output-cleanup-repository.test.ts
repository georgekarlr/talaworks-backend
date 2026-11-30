import test from 'node:test';
import assert from 'node:assert/strict';
import {createCleanupRepository} from '../src/storage/cleanup-repository.ts';
import {reconcileAttachmentRemoval} from '../src/storage/attachment-cleanup.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
const reservationId='10000000-0000-4000-8000-000000000001',destinationId='20000000-0000-4000-8000-000000000001',cleanupKey='30000000-0000-4000-8000-000000000001',objectId='40000000-0000-4000-8000-000000000001',fingerprint='a'.repeat(64);
const binding={destinationId,fingerprint,mode:'talaworks_managed' as const},target={reservationId,destinationId,cleanupKey,objectId,generation:'generation'};
function fixture(value:unknown){
 const calls:{sql:string;params?:readonly unknown[]}[]=[];
 const pool:TransferPool={async connect(){return {async query(sql,params){calls.push({sql,params});return {rows:sql.includes('bound_output_cleanup_target')?[{value}]:[]};},release(){}};}};
 return {calls,repo:createCleanupRepository(pool,binding,'output')};
}
test('output cleanup completes only through output-specific bound functions after verified absence',async()=>{
 const f=fixture(target);
 const result=await reconcileAttachmentRemoval(reservationId,f.repo,()=>({destinationId,async removeAndVerifyAbsent(t){assert.deepEqual(t,target);return 'verified_absent';}}));
 assert.deepEqual(result,{status:'released'});
 assert.deepEqual(f.calls.find(c=>c.sql.includes('bound_output_cleanup_target'))?.params,[reservationId,destinationId,fingerprint,'talaworks_managed']);
 assert.deepEqual(f.calls.find(c=>c.sql.includes('finish_bound_output_cleanup'))?.params,[reservationId,cleanupKey,objectId,'generation',destinationId,fingerprint,'talaworks_managed']);
 assert.equal(f.calls.some(c=>c.sql.includes('bound_storage_cleanup')),false);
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
