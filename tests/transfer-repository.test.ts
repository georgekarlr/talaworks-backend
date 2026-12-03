import test from 'node:test';
import assert from 'node:assert/strict';
import {createTransferRepository,type TransferPool} from '../src/storage/transfer-repository.ts';
const principalId='10000000-0000-4000-8000-000000000001',sessionId='10000000-0000-4000-8000-000000000002',submissionId='10000000-0000-4000-8000-000000000003',reservationId='10000000-0000-4000-8000-000000000004',slotId='10000000-0000-4000-8000-000000000005';
const input={expectedRevision:1,slotId,idempotencyKey:reservationId,bytes:123,mime:'application/pdf' as const,sha256:'a'.repeat(64)};
const projection={reservationId,submissionId,slotId,bytes:123,mime:'application/pdf',expiresAt:1000};
function fixture(value:unknown,failCommit=false){
 const calls:{sql:string;parameters?:readonly unknown[]}[]=[];const released:boolean[]=[];
 const pool:TransferPool={async connect(){return {async query(sql,parameters){calls.push({sql,parameters});if(failCommit&&sql==='COMMIT')throw Error('lost commit response');return {rows:sql.includes('service_reserve_attachment')?[{value}]:[]};},release(destroy){released.push(Boolean(destroy));}};}};
 return {pool,calls,released};
}
test('reserve uses verified transaction-local actor and parameterized scoped arguments',async()=>{
 const f=fixture(projection);let verified=0;
 const repo=createTransferRepository(f.pool,async()=>{verified++;return {principalId,sessionId};},submissionId);
 assert.deepEqual(await repo.reserve(input),projection);assert.equal(verified,1);
 assert.equal(f.calls[0].sql,'BEGIN');assert.equal(f.calls[1].sql,'SET LOCAL ROLE tw_attachment_service');
 const claim=f.calls.find(c=>c.sql.includes('set_config'))!;
 assert.deepEqual(JSON.parse(String(claim.parameters![0])),{sub:principalId,session_id:sessionId,is_anonymous:false});
 assert.deepEqual(f.calls.find(c=>c.sql.includes('service_reserve_attachment'))!.parameters,[submissionId,1,slotId,reservationId,123,'application/pdf','a'.repeat(64)]);
 assert.equal(f.calls.at(-1)?.sql,'COMMIT');assert.deepEqual(f.released,[false]);
});
test('mismatched projection and ambiguous commit both roll back and destroy connection, no retry',async()=>{
 for(const [value,fail] of [[{...projection,submissionId:principalId},false],[projection,true]] as const){
  const f=fixture(value,fail);const repo=createTransferRepository(f.pool,async()=>({principalId,sessionId}),submissionId);
  await assert.rejects(repo.reserve(input));
  assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');assert.deepEqual(f.released,[true]);
  assert.equal(f.calls.filter(c=>c.sql.includes('service_reserve_attachment')).length,1);
 }
});
test('invalid actor binding never touches database',async()=>{
 const f=fixture(projection);const repo=createTransferRepository(f.pool,async()=>({principalId:'invalid',sessionId}),submissionId);
 await assert.rejects(repo.reserve(input));assert.equal(f.calls.length,0);
});
