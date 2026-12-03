import test from 'node:test';
import assert from 'node:assert/strict';
import {createOutputTransferRepository} from '../src/storage/output-transfer-repository.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
import type {RuntimeDestination} from '../src/storage/destination-manifest.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submissionId=uid(1),draftId=uid(2),reservationId=uid(3),destinationId=uid(4),slotId=uid(5),objectId=uid(6),attemptId=uid(7);
const manifest:RuntimeDestination[]=[{destinationId,mode:'talaworks_managed',fingerprint:'a'.repeat(64)}];
const claim={submissionId,draftId,slotId,reservationId,destinationId,objectId,attemptId,draftRevision:1,expectedBytes:10,expectedSha256:'b'.repeat(64),expectedMime:'text/plain',allowedMimeTypes:['text/plain'],expiresAt:Date.now()+60000};
const result={draftId,submissionId,slotId,attachmentId:uid(8),revision:2,bytes:10,mime:'text/plain'};
const ref={objectId,generation:'version-1'},evidence={objectId,bytes:10,sha256:claim.expectedSha256,mime:claim.expectedMime};
const reserveInput={expectedRevision:1,slotId,idempotencyKey:uid(11),bytes:10,mime:'text/plain' as const,sha256:claim.expectedSha256};
const reservation={submissionId,draftId,slotId,reservationId,bytes:10,mime:'text/plain',expiresAt:claim.expiresAt};
function fixture(claimValue:unknown=claim,receiptValue:unknown=result,reservationValue:unknown=reservation){
 let actor={principalId:uid(9),sessionId:uid(10)},failCommit=false,failMarker=false;
 const calls:{sql:string;params?:readonly unknown[]}[]=[];
 const pool:TransferPool={async connect(){return {async query(sql,params){calls.push({sql,params});if(sql==='COMMIT'&&failCommit){failCommit=false;throw Error('uncertain transaction');}if(sql.includes('record_output_stored')&&failMarker){failMarker=false;throw Error('uncertain marker');}return {rows:sql.includes('attachment_bind_runtime')?[{ready:true}]:sql.includes('reserve_output_attachment')?[{value:reservationValue}]:sql.includes('claim_output_attachment')?[{value:claimValue}]:sql.includes('commit_verified_output')?[{value:receiptValue}]:[]};},release(){}};}};
 const repo=createOutputTransferRepository(pool,async()=>({...actor}),submissionId,draftId,manifest);
 return {calls,repo,changeActor:()=>{actor={...actor,sessionId:uid(99)};},failCommit:()=>{failCommit=true;},failMarker:()=>{failMarker=true;}};
}
test('output transfer uses only output functions and pinned receipt scope',async()=>{
 const f=fixture(),p=await f.repo.claim(reservationId,1);
 await f.repo.recordStored(p,ref);
 assert.deepEqual(await f.repo.commitVerified(p,ref,evidence),result);
 assert.deepEqual(f.calls.find(x=>x.sql.includes('claim_output_attachment'))?.params,[submissionId,draftId,reservationId,1]);
 assert.equal(f.calls.filter(x=>x.sql.includes('attachment_bind_runtime')).length,2);
 assert.equal(f.calls.some(x=>x.sql.includes('commit_verified_attachment')),false);
 assert.deepEqual(f.calls.find(x=>x.sql.includes('service_record_output_stored'))?.params,[submissionId,draftId,reservationId,attemptId,objectId,'version-1']);
 assert.deepEqual(f.calls.find(x=>x.sql.includes('service_commit_verified_output'))?.params,[submissionId,draftId,reservationId,attemptId,1,objectId,'version-1',10,claim.expectedSha256,'text/plain']);
 assert.equal(f.calls.some(x=>/tw_identity\.(reserve_output_attachment|claim_output_attachment|record_output_stored|commit_verified_output)\(/.test(x.sql)),false);
});
test('wrong case, draft or destination fails before accepting claim',async()=>{
 for(const bad of [{...claim,submissionId:uid(99)},{...claim,draftId:uid(99)},{...claim,destinationId:uid(99)}]){
  const f=fixture(bad);await assert.rejects(f.repo.claim(reservationId,1));
  assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');
 }
});
test('mismatched evidence or receipt cannot commit',async()=>{
 const f=fixture(claim,{...result,slotId:uid(99)}),p=await f.repo.claim(reservationId,1);
 await f.repo.recordStored(p,ref);
 await assert.rejects(f.repo.commitVerified(p,ref,{...evidence,bytes:11}));
 assert.equal(f.calls.some(x=>x.sql.includes('commit_verified_output')),false);
 await assert.rejects(f.repo.commitVerified(p,ref,evidence));
 assert.equal(f.calls.at(-1)?.sql,'ROLLBACK');
});

test('candidate reservation is bound to exact case, draft, slot and safe DTO',async()=>{
 const f=fixture();
 assert.deepEqual(await f.repo.reserve(reserveInput),reservation);
 assert.deepEqual(f.calls.find(x=>x.sql.includes('reserve_output_attachment'))?.params,[submissionId,draftId,1,slotId,uid(11),10,'text/plain',claim.expectedSha256]);
 for(const bad of [{...reservation,submissionId:uid(99)},{...reservation,draftId:uid(99)},{...reservation,slotId:uid(99)},{...reservation,bytes:11},{...reservation,filename:'hidden'}]){
  const g=fixture(claim,result,bad);await assert.rejects(g.repo.reserve(reserveInput));assert.equal(g.calls.at(-1)?.sql,'ROLLBACK');
 }
 const g=fixture();await assert.rejects(g.repo.reserve({...reserveInput,filename:'hidden'} as typeof reserveInput));assert.equal(g.calls.length,0);
});
test('claim is immutable and a second concurrent claim never reaches SQL',async()=>{
 const f=fixture(),first=f.repo.claim(reservationId,1);
 await assert.rejects(f.repo.claim(reservationId,1));
 const p=await first;
 assert.ok(Object.isFrozen(p));assert.ok(Object.isFrozen(p.allowedMimeTypes));
 assert.throws(()=>{p.expectedBytes=11;},TypeError);
 assert.equal(f.calls.filter(x=>x.sql.includes('claim_output_attachment')).length,1);
});
test('unacknowledged claim is never exposed or retried by the same repository',async()=>{
 const f=fixture();f.failCommit();await assert.rejects(f.repo.claim(reservationId,1));
 await assert.rejects(f.repo.claim(reservationId,1));
 assert.equal(f.calls.filter(x=>x.sql.includes('claim_output_attachment')).length,1);
});
test('commit requires confirmed marker and exact pinned generation; marker recovery is actor-independent',async()=>{
 const f=fixture(),p=await f.repo.claim(reservationId,1);
 await assert.rejects(f.repo.commitVerified(p,ref,evidence));assert.equal(f.calls.some(x=>x.sql.includes('commit_verified_output')),false);
 f.failMarker();await assert.rejects(f.repo.recordStored(p,ref));
 await assert.rejects(f.repo.recordStored(p,{...ref,generation:'other'}));
 await assert.rejects(f.repo.commitVerified(p,ref,evidence));
 f.changeActor();await f.repo.recordStored(p,ref);
 await assert.rejects(f.repo.commitVerified(p,{...ref,generation:'other'},evidence));
 await assert.rejects(f.repo.commitVerified(p,ref,evidence));
 assert.equal(f.calls.some(x=>x.sql.includes('commit_verified_output')),false);
 assert.equal(f.calls.filter(x=>x.sql.includes('record_output_stored')).length,2);
});
test('a successful marker and commit cannot be repeated or switched to another generation',async()=>{
 const f=fixture(),p=await f.repo.claim(reservationId,1);
 await f.repo.recordStored(p,ref);
 await assert.rejects(f.repo.recordStored(p,{...ref,generation:'other'}));
 await assert.rejects(f.repo.commitVerified(p,{...ref,generation:'other'},evidence));
 assert.deepEqual(await f.repo.commitVerified(p,ref,evidence),result);
 await assert.rejects(f.repo.commitVerified(p,ref,evidence));
 assert.equal(f.calls.filter(x=>x.sql.includes('commit_verified_output')).length,1);
});
