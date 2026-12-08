import test from 'node:test';
import assert from 'node:assert/strict';
import {createHttpTransferRepository} from '../src/storage/http-transfer-repository.ts';
import type {TransferHttpOperation} from '../src/storage/attachment-http-identity.ts';
import type {RuntimeDestination} from '../src/storage/destination-manifest.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submission=uid(1),actor={principalId:uid(2),sessionId:uid(3)},destination=uid(4),reservation=uid(5),slot=uid(6),key=uid(7),objectId=uid(8),attemptId=uid(9),attachmentId=uid(10),sha256='a'.repeat(64),mime='application/pdf' as const;
const manifest:RuntimeDestination[]=[{destinationId:destination,mode:'talaworks_managed',fingerprint:'b'.repeat(64)}];
const input={expectedRevision:1,slotId:slot,idempotencyKey:key,bytes:42,mime,sha256};
const claim={reservationId:reservation,attemptId,destinationId:destination,objectId,draftRevision:1,expectedBytes:42,expectedSha256:sha256,expectedMime:mime,allowedMimeTypes:[mime],expiresAt:Date.now()+60000};
const ref={objectId,generation:'fixture-generation'},evidence={objectId,bytes:42,sha256,mime};
function fixture(){
 let verified=0,revoked=false,mode='normal';
 const calls:{operation:TransferHttpOperation;args:Record<string,unknown>}[]=[];
 const client={async transfer(operation:TransferHttpOperation,args:Record<string,unknown>){
  calls.push({operation,args});assert.equal(args.p_submission,submission);assert.deepEqual(args.p_manifest,manifest);
  if(operation==='recordStored'){assert.equal(Object.hasOwn(args,'p_actor'),false);assert.equal(args.p_destination,destination);return true;}
  assert.equal(args.p_actor,actor.principalId);assert.equal(args.p_session,actor.sessionId);
  switch(operation){
   case 'reserve':return {reservationId:reservation,submissionId:mode==='foreign'?uid(99):submission,slotId:slot,expiresAt:Date.now()+60000,bytes:42,mime};
   case 'claim':return {...claim,destinationId:mode==='foreign'?uid(99):destination};
   case 'commitVerified':return {attachmentId,submissionId:submission,slotId:slot,revision:2,bytes:mode==='foreign'?43:42,mime};
   case 'downloadTarget':return {submissionId:submission,attachmentId,destinationId:mode==='foreign'?uid(99):destination,objectId,generation:ref.generation,bytes:42,sha256,mime};
  }
 }};
 const repo=createHttpTransferRepository(client,async()=>{verified++;if(revoked)throw Error('revoked');return actor;},submission,manifest);
 return {repo,calls,verified:()=>verified,revoke:()=>{revoked=true;},foreign:()=>{mode='foreign';}};
}
test('candidate HTTP repository maps five atomic operations and revalidates actor before each actor-bound call',async()=>{
 const f=fixture();
 assert.equal((await f.repo.reserve(input)).reservationId,reservation);
 const claimed=await f.repo.claim(reservation,1);assert.deepEqual(claimed,claim);
 await f.repo.recordStored(claimed,ref);
 assert.equal((await f.repo.commitVerified(claimed,ref,evidence)).attachmentId,attachmentId);
 assert.equal((await f.repo.downloadTarget(attachmentId)).generation,ref.generation);
 assert.equal(f.verified(),4);
 assert.deepEqual(f.calls.map(x=>x.operation),['reserve','claim','recordStored','commitVerified','downloadTarget']);
 assert.deepEqual(f.calls[3].args,{p_actor:actor.principalId,p_session:actor.sessionId,p_submission:submission,p_manifest:manifest,p_destination:destination,p_res:reservation,p_attempt:attemptId,p_revision:1,p_object:objectId,p_generation:ref.generation,p_bytes:42,p_sha256:sha256,p_mime:mime});
});
test('candidate HTTP repository records known generation after revocation but cannot commit or download',async()=>{
 const f=fixture();f.revoke();
 await f.repo.recordStored(claim,ref);
 await assert.rejects(f.repo.commitVerified(claim,ref,evidence),/revoked/);
 await assert.rejects(f.repo.downloadTarget(attachmentId),/revoked/);
 assert.deepEqual(f.calls.map(x=>x.operation),['recordStored']);
});
test('candidate HTTP repository rejects mismatched evidence and foreign provider projections',async()=>{
 const f=fixture();
 await assert.rejects(f.repo.commitVerified(claim,ref,{...evidence,sha256:'c'.repeat(64)}));
 await assert.rejects(f.repo.recordStored(claim,{...ref,objectId:uid(99)}));
 assert.equal(f.calls.length,0);
 f.foreign();
 await assert.rejects(f.repo.reserve(input));
 await assert.rejects(f.repo.claim(reservation,1));
 await assert.rejects(f.repo.commitVerified(claim,ref,evidence));
 await assert.rejects(f.repo.downloadTarget(attachmentId));
 assert.equal(f.calls.length,4);
});
test('candidate HTTP repository rejects absent or duplicate destination manifests',()=>{
 const client={transfer:async()=>true},verify=async()=>actor;
 for(const m of [[],[manifest[0],manifest[0]],[{...manifest[0],fingerprint:'bad'}]])assert.throws(()=>createHttpTransferRepository(client,verify,submission,m));
});
