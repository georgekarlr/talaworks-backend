import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createWorkflowAttachmentReadback,parseWorkflowReservationReceipt,type WorkflowStoredTarget,type WorkflowReadBinding} from '../src/workflow/workflow-attachment-transfer-contract.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:2,stepInstanceId:u(6),templateId:u(7),submissionId:u(8),visitRevision:3,stepRevision:2,submissionRevision:4};
const data=Buffer.from('test data'),sha256=createHash('sha256').update(data).digest('hex');
const request={scope,fieldId:u(9),requestKey:u(10),bytes:data.length,mime:'application/pdf' as const,sha256};
const receipt={reservationId:u(11),submissionId:scope.submissionId,fieldId:request.fieldId,visitRevision:4,stepRevision:2,submissionRevision:5,bytes:data.length,mime:request.mime,expiresAt:10000,state:'reserved'};
const target:WorkflowStoredTarget={scope:{...scope,visitRevision:4,submissionRevision:5},reservationId:receipt.reservationId,fieldId:request.fieldId,requestKey:request.requestKey,transferAttemptId:u(12),destinationId:u(13),mode:'talaworks_managed',fingerprint:'a'.repeat(64),objectId:u(14),generation:'generation-1',bytes:data.length,mime:request.mime,sha256,expiresAt:receipt.expiresAt,state:'stored'};
function setup(values:unknown[]=[target,target],chunks:Uint8Array[]=[data],now=()=>1){
 let reads=0,calls=0;
 const binding:WorkflowReadBinding={destinationId:target.destinationId,mode:target.mode,fingerprint:target.fingerprint,store:{destinationId:target.destinationId,reader(ref){assert.deepEqual(ref,{objectId:target.objectId,generation:target.generation});reads++;return {async *read(id,limit){assert.equal(id,target.objectId);assert.equal(limit,data.length);yield* chunks;}};}}};
 const repo={async status(s:typeof scope,r:string){assert.deepEqual(s,target.scope);assert.equal(r,receipt.reservationId);return values[calls++];}};
 return {binding,repo,run:(signal=new AbortController().signal)=>createWorkflowAttachmentReadback(repo,[binding],now)(request,receipt,signal),counts:()=>({calls,reads})};
}
test('strict reservation receipt pins original metadata and resulting revisions',()=>{
 assert.deepEqual(parseWorkflowReservationReceipt(receipt,request),receipt);
 for(const bad of [{...receipt,submissionId:u(99)},{...receipt,fieldId:u(99)},{...receipt,visitRevision:3},{...receipt,stepRevision:3},{...receipt,submissionRevision:6},{...receipt,bytes:1},{...receipt,mime:'image/png'},{...receipt,expiresAt:0},{...receipt,state:'committed'},{...receipt,filename:'hidden.pdf'},{...receipt,objectId:u(14)}])assert.throws(()=>parseWorkflowReservationReceipt(bad,request));
 assert.throws(()=>parseWorkflowReservationReceipt(receipt,{...request,scope:{...scope,visitRevision:2147483647}}));
});
test('exact stored generation is verified in chunks and reread without mutation',async()=>{
 const s=setup([target,target],[data.subarray(0,2),data.subarray(2)]);assert.deepEqual(await s.run(),target);assert.deepEqual(s.counts(),{calls:2,reads:1});
});
test('wrong scope, binding, request, generation shape or pending state fails before read',async()=>{
 for(const bad of [{...target,scope:{...target.scope,applicantId:u(99)}},{...target,scope:{...target.scope,stepRevision:3}},{...target,destinationId:u(99)},{...target,fingerprint:'b'.repeat(64)},{...target,mode:'byos'},{...target,requestKey:u(99)},{...target,reservationId:u(99)},{...target,fieldId:u(99)},{...target,sha256:'b'.repeat(64)},{...target,expiresAt:9999},{...target,state:'removal_pending'},{...target,generation:'a/b'},{...target,filename:'hidden.pdf'}]){const s=setup([bad]);await assert.rejects(s.run());assert.equal(s.counts().reads,0);}
});
test('short, excess or corrupt content never produces evidence',async()=>{
 for(const chunks of [[data.subarray(1)],[Buffer.concat([data,data])],[Buffer.alloc(data.length,1)]]){const s=setup([target,target],chunks);await assert.rejects(s.run());assert.deepEqual(s.counts(),{calls:1,reads:1});}
});
test('second authorized status must match claim, object, generation and state',async()=>{
 for(const drift of [{...target,generation:'generation-2'},{...target,transferAttemptId:u(99)},{...target,objectId:u(99)},{...target,state:'released'},null]){const s=setup([target,drift]);await assert.rejects(s.run());assert.deepEqual(s.counts(),{calls:2,reads:1});}
});
test('expiry, abort, wrong store and duplicate manifest fail closed',async()=>{
 const expired=setup([target,target],[data],()=>receipt.expiresAt);await assert.rejects(expired.run());assert.deepEqual(expired.counts(),{calls:0,reads:0});
 const controller=new AbortController();controller.abort();const aborted=setup();await assert.rejects(aborted.run(controller.signal));assert.equal(aborted.counts().reads,0);
 let t=0;const during=setup([target,target],[data],()=>++t>=5?receipt.expiresAt:1);await assert.rejects(during.run());
 const s=setup();assert.throws(()=>createWorkflowAttachmentReadback(s.repo,[s.binding,s.binding]));assert.throws(()=>createWorkflowAttachmentReadback(s.repo,[{...s.binding,store:{...s.binding.store,destinationId:u(99)}}]));
});
