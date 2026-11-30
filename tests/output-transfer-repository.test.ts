import test from 'node:test';
import assert from 'node:assert/strict';
import {createOutputTransferRepository} from '../src/storage/output-transfer-repository.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
import type {RuntimeDestination} from '../src/storage/destination-manifest.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submissionId=uid(1),draftId=uid(2),reservationId=uid(3),destinationId=uid(4),slotId=uid(5),objectId=uid(6),attemptId=uid(7);
const manifest:RuntimeDestination[]=[{destinationId,mode:'talaworks_managed',fingerprint:'a'.repeat(64)}];
const claim={draftId,slotId,reservationId,destinationId,objectId,attemptId,draftRevision:1,expectedBytes:10,expectedSha256:'b'.repeat(64),expectedMime:'text/plain',allowedMimeTypes:['text/plain'],expiresAt:Date.now()+60000};
const result={draftId,submissionId,slotId,attachmentId:uid(8),revision:2,bytes:10,mime:'text/plain'};
const ref={objectId,generation:'version-1'},evidence={objectId,bytes:10,sha256:claim.expectedSha256,mime:claim.expectedMime};
function fixture(claimValue:unknown=claim,receiptValue:unknown=result){
 const calls:{sql:string;params?:readonly unknown[]}[]=[];
 const pool:TransferPool={async connect(){return {async query(sql,params){calls.push({sql,params});return {rows:sql.includes('attachment_bind_runtime')?[{ready:true}]:sql.includes('claim_output_attachment')?[{value:claimValue}]:sql.includes('commit_verified_output')?[{value:receiptValue}]:[]};},release(){}};}};
 const repo=createOutputTransferRepository(pool,async()=>({principalId:uid(9),sessionId:uid(10)}),submissionId,draftId,manifest);
 return {calls,repo};
}
test('output transfer uses only output functions and pinned receipt scope',async()=>{
 const f=fixture(),p=await f.repo.claim(reservationId,1);
 await f.repo.recordStored(p,ref);
 assert.deepEqual(await f.repo.commitVerified(p,ref,evidence),result);
 assert.deepEqual(f.calls.find(x=>x.sql.includes('claim_output_attachment'))?.params,[draftId,reservationId,1]);
 assert.equal(f.calls.filter(x=>x.sql.includes('attachment_bind_runtime')).length,2);
 assert.equal(f.calls.some(x=>x.sql.includes('commit_verified_attachment')),false);
});
test('wrong draft or destination fails before accepting claim',async()=>{
 for(const bad of [{...claim,draftId:uid(99)},{...claim,destinationId:uid(99)}]){
  const f=fixture(bad);await assert.rejects(f.repo.claim(reservationId,1));
  assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');
 }
});
test('mismatched evidence or receipt cannot commit',async()=>{
 const f=fixture(claim,{...result,slotId:uid(99)}),p=await f.repo.claim(reservationId,1);
 await assert.rejects(f.repo.commitVerified(p,ref,{...evidence,bytes:11}));
 assert.equal(f.calls.some(x=>x.sql.includes('commit_verified_output')),false);
 await assert.rejects(f.repo.commitVerified(p,ref,evidence));
 assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');
});
