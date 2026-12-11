import test from 'node:test';
import assert from 'node:assert/strict';
import {createHttpOutputTransferRepository} from '../src/storage/http-output-transfer-repository.ts';
import type {OutputTransferHttpOperation} from '../src/storage/attachment-http-identity.ts';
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
 let actor={principalId:uid(9),sessionId:uid(10)},failMarker=false,failClaim=false,failCommit=false;
 const calls:{operation:OutputTransferHttpOperation;args:Record<string,unknown>}[]=[];
 const repo=createHttpOutputTransferRepository({async outputTransfer(operation,args){calls.push({operation,args});
  if(operation==='recordStored'&&failMarker){failMarker=false;throw Error('uncertain marker');}
  if(operation==='claim'&&failClaim)throw Error('uncertain claim');
  if(operation==='commitVerified'&&failCommit)throw Error('uncertain commit');
  return operation==='reserve'?reservationValue:operation==='claim'?claimValue:operation==='recordStored'?true:receiptValue;
 }},async()=>({...actor}),submissionId,draftId,manifest);
 return {repo,calls,changeActor:()=>{actor={...actor,sessionId:uid(99)};},failMarker:()=>{failMarker=true;},failClaim:()=>{failClaim=true;},failCommit:()=>{failCommit=true;}};
}
test('maps exact scoped output RPCs and validates the receipt',async()=>{
 const f=fixture(),base={p_submission:submissionId,p_draft:draftId,p_manifest:manifest},actor={p_actor:uid(9),p_session:uid(10)};
 assert.deepEqual(await f.repo.reserve(reserveInput),reservation);
 const p=await f.repo.claim(reservationId,1);
 await f.repo.recordStored(p,ref);
 assert.deepEqual(await f.repo.commitVerified(p,ref,evidence),result);
 assert.deepEqual(f.calls,[{operation:'reserve',args:{...base,...actor,p_revision:1,p_slot:slotId,p_key:uid(11),p_bytes:10,p_mime:'text/plain',p_sha256:claim.expectedSha256}},{operation:'claim',args:{...base,...actor,p_res:reservationId,p_revision:1}},{operation:'recordStored',args:{...base,p_destination:destinationId,p_res:reservationId,p_attempt:attemptId,p_object:objectId,p_generation:'version-1'}},{operation:'commitVerified',args:{...base,...actor,p_destination:destinationId,p_res:reservationId,p_attempt:attemptId,p_revision:1,p_object:objectId,p_generation:'version-1',p_bytes:10,p_sha256:claim.expectedSha256,p_mime:'text/plain'}}]);
});
test('wrong submission draft destination or extra metadata cannot become a claim',async()=>{
 for(const bad of [{...claim,submissionId:uid(99)},{...claim,draftId:uid(99)},{...claim,destinationId:uid(99)},{...claim,filename:'hidden'}]){
  const f=fixture(bad);await assert.rejects(f.repo.claim(reservationId,1));await assert.rejects(f.repo.claim(reservationId,1));assert.equal(f.calls.length,1);
 }
 const f=fixture();await assert.rejects(f.repo.reserve({...reserveInput,filename:'hidden'} as typeof reserveInput));assert.equal(f.calls.length,0);
});
test('single immutable claim and uncertain outcomes do not retry',async()=>{
 const f=fixture(),first=f.repo.claim(reservationId,1);await assert.rejects(f.repo.claim(reservationId,1));const p=await first;
 assert.ok(Object.isFrozen(p));assert.ok(Object.isFrozen(p.allowedMimeTypes));
 await f.repo.recordStored(p,ref);f.failCommit();await assert.rejects(f.repo.commitVerified(p,ref,evidence));await assert.rejects(f.repo.commitVerified(p,ref,evidence));
 assert.equal(f.calls.filter(x=>x.operation==='commitVerified').length,1);
 const g=fixture();g.failClaim();await assert.rejects(g.repo.claim(reservationId,1));await assert.rejects(g.repo.claim(reservationId,1));assert.equal(g.calls.length,1);
});
test('late marker recovery is actor independent but commit needs same session and confirmed exact generation',async()=>{
 const f=fixture(),p=await f.repo.claim(reservationId,1);
 await assert.rejects(f.repo.commitVerified(p,ref,evidence));
 f.failMarker();await assert.rejects(f.repo.recordStored(p,ref));
 await assert.rejects(f.repo.recordStored(p,{...ref,generation:'other'}));
 await assert.rejects(f.repo.commitVerified(p,ref,evidence));
 f.changeActor();await f.repo.recordStored(p,ref);
 await assert.rejects(f.repo.commitVerified(p,ref,evidence));
 assert.equal(f.calls.filter(x=>x.operation==='commitVerified').length,0);
 assert.equal(f.calls.filter(x=>x.operation==='recordStored').length,2);
});
test('rejects mismatched evidence and receipt scope',async()=>{
 const f=fixture(claim,{...result,slotId:uid(99)}),p=await f.repo.claim(reservationId,1);
 await f.repo.recordStored(p,ref);
 await assert.rejects(f.repo.commitVerified(p,ref,{...evidence,bytes:11}));
 assert.equal(f.calls.filter(x=>x.operation==='commitVerified').length,0);
 await assert.rejects(f.repo.commitVerified(p,ref,evidence));
 assert.equal(f.calls.filter(x=>x.operation==='commitVerified').length,1);
});
test('rejects malformed or duplicate manifest',()=>{
 for(const m of [[],[manifest[0],manifest[0]],[{...manifest[0],fingerprint:'bad'}]])assert.throws(()=>createHttpOutputTransferRepository({outputTransfer:async()=>null},async()=>({principalId:uid(9),sessionId:uid(10)}),submissionId,draftId,m));
});
