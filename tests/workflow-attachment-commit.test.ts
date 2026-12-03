import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createWorkflowAttachmentCommit,type WorkflowCommitRepository} from '../src/workflow/workflow-attachment-commit.ts';
import type {WorkflowReadBinding,WorkflowStoredTarget} from '../src/workflow/workflow-attachment-transfer-contract.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:2,stepInstanceId:u(6),templateId:u(7),submissionId:u(8),visitRevision:3,stepRevision:2,submissionRevision:4};
const bytes=Buffer.from('workflow bytes'),sha256=createHash('sha256').update(bytes).digest('hex');
const request={scope,fieldId:u(9),requestKey:u(10),bytes:bytes.length,mime:'application/pdf' as const,sha256};
const reserved={reservationId:u(11),submissionId:scope.submissionId,fieldId:request.fieldId,visitRevision:4,stepRevision:2,submissionRevision:5,bytes:bytes.length,mime:request.mime,expiresAt:10000,state:'reserved'};
const stored:WorkflowStoredTarget={scope:{...scope,visitRevision:4,submissionRevision:5},reservationId:reserved.reservationId,fieldId:request.fieldId,requestKey:request.requestKey,transferAttemptId:u(12),destinationId:u(13),mode:'talaworks_managed',fingerprint:'a'.repeat(64),objectId:u(14),generation:'generation-1',bytes:bytes.length,mime:request.mime,sha256,expiresAt:reserved.expiresAt,state:'stored'};
const receipt={attachmentId:u(15),reservationId:stored.reservationId,submissionId:scope.submissionId,fieldId:stored.fieldId,bytes:stored.bytes,mime:stored.mime,visitRevision:5,stepRevision:2,submissionRevision:6,state:'committed'};
const record={target:stored,receipt};
function setup(o:{lookup?:()=>Promise<unknown>;commit?:()=>Promise<unknown>;statuses?:unknown[];read?:Uint8Array;now?:()=>number}={}){
 const calls:string[]=[],controller=new AbortController();let i=0;
 const repo:WorkflowCommitRepository={async lookupCommitted(t){calls.push('lookup');assert.deepEqual(t,stored);return o.lookup?await o.lookup():null;},async status(s,id){calls.push('status');assert.deepEqual(s,stored.scope);assert.equal(id,stored.reservationId);return o.statuses?o.statuses[i++]:stored;},async commitVerified(t){calls.push('commit');assert.deepEqual(t,stored);return o.commit?await o.commit():record;}};
 const binding:WorkflowReadBinding={destinationId:stored.destinationId,mode:stored.mode,fingerprint:stored.fingerprint,store:{destinationId:stored.destinationId,reader(ref){calls.push('reader');assert.deepEqual(ref,{objectId:stored.objectId,generation:stored.generation});return {async *read(){yield o.read??bytes;}};}}};
 const ops=createWorkflowAttachmentCommit(repo,[binding],o.now??(()=>1));
 return {calls,controller,commit:(t:unknown=stored)=>ops.commit(request,reserved,t,controller.signal),recover:(t:unknown=stored)=>ops.recover(request,reserved,t,controller.signal)};
}
test('fresh commit uses exact readback and returns only public receipt once',async()=>{
 const s=setup();assert.deepEqual(await s.commit(),receipt);await assert.rejects(s.commit());assert.deepEqual(s.calls,['lookup','status','reader','status','commit']);
});
test('existing immutable commit recovers even after reservation expiry without provider access',async()=>{
 const s=setup({lookup:async()=>record,now:()=>reserved.expiresAt});assert.deepEqual(await s.commit(),receipt);assert.deepEqual(await s.recover(),receipt);assert.deepEqual(s.calls,['lookup','lookup']);
});
test('explicit recovery absent or denied never performs a write',async()=>{
 const s=setup();assert.equal(await s.recover(),null);assert.deepEqual(s.calls,['lookup']);const d=setup({lookup:async()=>{throw Error('denied');}});await assert.rejects(d.recover());await assert.rejects(d.commit());assert.deepEqual(d.calls,['lookup','lookup']);
});
test('malformed evidence and mismatching historical receipts fail closed',async()=>{
 const s=setup();await assert.rejects(s.commit({...stored,filename:'private.pdf'}));assert.deepEqual(s.calls,[]);
 for(const bad of [{target:{...stored,generation:'different'},receipt},{target:stored,receipt:{...receipt,visitRevision:6}},{target:stored,receipt:{...receipt,filename:'private.pdf'}}]){const a=setup({lookup:async()=>bad});await assert.rejects(a.commit());assert.deepEqual(a.calls,['lookup']);}
});
test('status drift or corrupt bytes never reach commit',async()=>{
 const a=setup({statuses:[{...stored,generation:'different'}]});await assert.rejects(a.commit());assert.deepEqual(a.calls,['lookup','status']);
 const b=setup({statuses:[stored,{...stored,objectId:u(99)}]});await assert.rejects(b.commit());assert.deepEqual(b.calls,['lookup','status','reader','status']);
 const c=setup({read:Buffer.alloc(bytes.length,1)});await assert.rejects(c.commit());assert.deepEqual(c.calls,['lookup','status','reader']);
});
test('unknown commit response never retries; separate lookup recovers exact outcome',async()=>{
 let committed=false;const s=setup({lookup:async()=>committed?record:null,commit:async()=>{committed=true;throw Error('lost response');}});await assert.rejects(s.commit());await assert.rejects(s.commit());assert.deepEqual(await s.recover(),receipt);assert.deepEqual(s.calls,['lookup','status','reader','status','commit','lookup']);
});
test('expiry and cancellation fail before mutation; invalid acknowledgement is not success',async()=>{
 const a=setup({now:()=>reserved.expiresAt});await assert.rejects(a.commit());assert.deepEqual(a.calls,['lookup']);
 const b=setup();b.controller.abort();await assert.rejects(b.commit());assert.deepEqual(b.calls,[]);
 const c=setup({commit:async()=>({target:stored,receipt:{...receipt,attachmentId:'not-an-id'}})});await assert.rejects(c.commit());assert.deepEqual(c.calls,['lookup','status','reader','status','commit']);
});
