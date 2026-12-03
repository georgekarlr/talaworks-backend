import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createWorkflowAttachmentTransfer,type WorkflowTransferBinding,type WorkflowTransferClaim,type WorkflowTransferRepository} from '../src/workflow/workflow-attachment-transfer.ts';
import type {WorkflowStoredTarget} from '../src/workflow/workflow-attachment-transfer-contract.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:2,stepInstanceId:u(6),templateId:u(7),submissionId:u(8),visitRevision:3,stepRevision:2,submissionRevision:4};
const bytes=Buffer.from('workflow bytes'),sha256=createHash('sha256').update(bytes).digest('hex');
const request={scope,fieldId:u(9),requestKey:u(10),bytes:bytes.length,mime:'application/pdf' as const,sha256};
const receipt={reservationId:u(11),submissionId:scope.submissionId,fieldId:request.fieldId,visitRevision:4,stepRevision:2,submissionRevision:5,bytes:bytes.length,mime:request.mime,expiresAt:10000,state:'reserved'};
const claim:WorkflowTransferClaim={scope:{...scope,visitRevision:4,submissionRevision:5},reservationId:receipt.reservationId,fieldId:request.fieldId,requestKey:request.requestKey,transferAttemptId:u(12),destinationId:u(13),mode:'talaworks_managed',fingerprint:'a'.repeat(64),objectId:u(14),bytes:bytes.length,mime:request.mime,sha256,expiresAt:receipt.expiresAt,state:'claimed'};
const stored:WorkflowStoredTarget={...claim,generation:'generation-1',state:'stored'};
function setup(overrides:{claim?:unknown;marker?:unknown;statuses?:unknown[];put?:()=>Promise<unknown>;record?:()=>Promise<unknown>;clock?:()=>number;mode?:'talaworks_managed'|'byos'}={}){
 const mode=overrides.mode??claim.mode,actualClaim={...claim,mode},actualStored={...stored,mode};
 const calls:string[]=[],controller=new AbortController();let i=0;
 const repo:WorkflowTransferRepository={async claim(s,id){calls.push('claim');assert.deepEqual(s,claim.scope);assert.equal(id,receipt.reservationId);return overrides.claim??actualClaim;},async recordStored(c,ref){calls.push('marker');assert.deepEqual(c,actualClaim);assert.deepEqual(ref,{objectId:claim.objectId,generation:stored.generation});return overrides.record?await overrides.record():overrides.marker??actualStored;},async status(s,id){calls.push('status');assert.deepEqual(s,claim.scope);assert.equal(id,receipt.reservationId);return overrides.statuses?overrides.statuses[i++]:actualStored;}};
 const binding:WorkflowTransferBinding={destinationId:claim.destinationId,mode,fingerprint:claim.fingerprint,store:{destinationId:claim.destinationId,async put(r,b){calls.push('put');assert.equal(r.objectId,claim.objectId);assert.equal(r.expectedSha256,sha256);assert.deepEqual(b,bytes);return overrides.put?await overrides.put() as {objectId:string;generation:string}:{objectId:claim.objectId,generation:stored.generation};},reader(ref){calls.push('reader');assert.deepEqual(ref,{objectId:claim.objectId,generation:stored.generation});return {async *read(){yield bytes;}};}}};
 const run=createWorkflowAttachmentTransfer(repo,[binding],overrides.clock??(()=>1));
 return {calls,repo,binding,controller,run:(input=bytes)=>run(request,receipt,input,controller.signal)};
}
test('managed and BYOS transfer claim, store marker and exact readback in order',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const){const s=setup({mode});assert.deepEqual(await s.run(),{...stored,mode});assert.deepEqual(s.calls,['claim','put','marker','status','reader','status']);await assert.rejects(s.run());assert.equal(s.calls.length,6);}
});
test('bad input or aborted request never consumes claim',async()=>{
 const bad=setup();await assert.rejects(bad.run(Buffer.alloc(bytes.length,1)));assert.deepEqual(bad.calls,[]);
 const abort=setup();abort.controller.abort();await assert.rejects(abort.run());assert.deepEqual(abort.calls,[]);
 const expired=setup({clock:()=>receipt.expiresAt});await assert.rejects(expired.run());assert.deepEqual(expired.calls,[]);
});
test('mismatched or replayed claim cannot write',async()=>{
 for(const bad of [{...claim,state:'stored'},{...claim,scope:{...claim.scope,submissionRevision:6}},{...claim,requestKey:u(99)},{...claim,fingerprint:'b'.repeat(64)},{...claim,destinationId:u(99)},{...claim,mode:'byos'},{...claim,filename:'private.pdf'}]){const s=setup({claim:bad});await assert.rejects(s.run());assert.deepEqual(s.calls,['claim']);}
});
test('unknown put or marker outcome is not retried and no readback follows',async()=>{
 const put=setup({put:async()=>{throw Error('lost provider response');}});await assert.rejects(put.run());await assert.rejects(put.run());assert.deepEqual(put.calls,['claim','put']);
 const marker=setup({record:async()=>{throw Error('lost marker response');}});await assert.rejects(marker.run());await assert.rejects(marker.run());assert.deepEqual(marker.calls,['claim','put','marker']);
 const wrong=setup({put:async()=>({objectId:u(99),generation:'wrong'})});await assert.rejects(wrong.run());assert.deepEqual(wrong.calls,['claim','put']);
});
test('known generation is recorded even when cancellation follows provider write',async()=>{
 const s=setup({put:async()=>{s.controller.abort();return {objectId:claim.objectId,generation:stored.generation};}});await assert.rejects(s.run());assert.deepEqual(s.calls,['claim','put','marker']);
});
test('marker and subsequent status must preserve exact claim and generation',async()=>{
 const marker=setup({marker:{...stored,generation:'different'}});await assert.rejects(marker.run());assert.deepEqual(marker.calls,['claim','put','marker']);
 const drift=setup({statuses:[{...stored,transferAttemptId:u(99)}]});await assert.rejects(drift.run());assert.deepEqual(drift.calls,['claim','put','marker','status']);
 const late=setup({statuses:[stored,{...stored,generation:'different'}]});await assert.rejects(late.run());assert.deepEqual(late.calls,['claim','put','marker','status','reader','status']);
});
test('last revision reservation cannot consume a durable claim or provider write',async()=>{
 for(const key of ['visitRevision','submissionRevision'] as const){
  const s=setup(),original={...request,scope:{...scope,[key]:2147483646}},last={...receipt,[key]:2147483647};
  await assert.rejects(createWorkflowAttachmentTransfer(s.repo,[s.binding],()=>1)(original,last,bytes,s.controller.signal));
  assert.deepEqual(s.calls,[]);
 }
});
