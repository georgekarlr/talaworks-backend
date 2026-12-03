import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {preflightNewWorkflowAttachment,workflowAttachmentReadiness,type AttachmentDraftContext} from '../src/workflow/workflow-attachment-preflight.ts';
import {createWorkflowAttachmentTransfer,type WorkflowTransferBinding,type WorkflowTransferRepository,type WorkflowTransferClaim} from '../src/workflow/workflow-attachment-transfer.ts';
import {createWorkflowAttachmentCommit,type WorkflowCommitRepository,type WorkflowCommitReceipt} from '../src/workflow/workflow-attachment-commit.ts';
import {createWorkflowAttachmentReadback,type WorkflowStoredTarget} from '../src/workflow/workflow-attachment-transfer-contract.ts';
import type {WorkflowAttachmentScope} from '../src/workflow/workflow-attachments.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const owner={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:2,stepInstanceId:u(6),templateId:u(7),submissionId:u(8)};
const scope={...owner,visitRevision:1,stepRevision:1,submissionRevision:1};
const fieldId=u(9),reservationId=u(11),attachmentId=u(15);
const bytes=Buffer.from('synthetic lifecycle bytes'),sha256=createHash('sha256').update(bytes).digest('hex');
const form={title:'Application',instructions:'',fields:[{id:fieldId,label:'Supporting document',description:'',required:true,type:'attachment',minFiles:1,maxFiles:1,maxBytes:1000,allowedMimeTypes:['application/pdf']}]};
const input={fieldId,requestKey:u(10),bytes:bytes.length,mime:'application/pdf',sha256,visitRevision:1,stepRevision:1,submissionRevision:1};
function draft(current:WorkflowAttachmentScope,rows:unknown[]):AttachmentDraftContext{return {scope:current,state:'draft',form,answers:{},snapshot:{scope:current,rows},conditional:null};}
const request=preflightNewWorkflowAttachment(draft(scope,[]),input);
const reserveScope={...scope,visitRevision:2,submissionRevision:2};
const reserved={reservationId,submissionId:scope.submissionId,fieldId,visitRevision:2,stepRevision:1,submissionRevision:2,bytes:bytes.length,mime:request.mime,expiresAt:10000,state:'reserved'};
const receipt:WorkflowCommitReceipt={attachmentId,reservationId,submissionId:scope.submissionId,fieldId,bytes:bytes.length,mime:request.mime,visitRevision:3,stepRevision:1,submissionRevision:3,state:'committed'};
// Shared in-memory fixture only: models the required atomic repository contract,
// not proof of actual DB locks, authorization, quota or cross-process behavior.
function setup(mode:'talaworks_managed'|'byos'='talaworks_managed'){
 const claim:WorkflowTransferClaim={scope:reserveScope,reservationId,fieldId,requestKey:request.requestKey,transferAttemptId:u(12),destinationId:u(13),mode,fingerprint:'a'.repeat(64),objectId:u(14),bytes:bytes.length,mime:request.mime,sha256,expiresAt:reserved.expiresAt,state:'claimed'};
 let state:'reserved'|'claimed'|'stored'|'committed'='reserved',stored:WorkflowStoredTarget|undefined,record:{target:WorkflowStoredTarget;receipt:WorkflowCommitReceipt}|undefined,object:Uint8Array|undefined;
 let clock=1,puts=0,reads=0,commits=0,commitCalls=0,lookups=0;
 let frozen=false,authorized=true,loseAck=false,freezeAtCommit=false,losePutAck=false,loseMarkerAck=false;
 let beforeCommit:()=>Promise<void>=async()=>{};
 const verify=(s:WorkflowAttachmentScope,r:string)=>{assert.deepEqual(s,reserveScope);assert.equal(r,reservationId);if(!authorized||frozen||clock>=reserved.expiresAt)throw Error('not editable');};
 const repo:WorkflowTransferRepository&WorkflowCommitRepository={
  async claim(s,r){verify(s,r);if(state!=='reserved')throw Error('already claimed');state='claimed';return structuredClone(claim);},
  async recordStored(c,ref){assert.deepEqual(c,claim);assert.deepEqual(ref,{objectId:claim.objectId,generation:'generation-1'});assert.equal(state,'claimed');stored={...structuredClone(c),generation:ref.generation,state:'stored'};state='stored';if(loseMarkerAck)throw Error('lost marker response');return structuredClone(stored);},
  async status(s,r){verify(s,r);if(state!=='stored'||!stored)throw Error('not stored');return structuredClone(stored);},
  async lookupCommitted(t){lookups++;if(!authorized)throw Error('denied');assert.deepEqual(t,stored);return record?structuredClone(record):null;},
  async commitVerified(t){commitCalls++;await beforeCommit();if(freezeAtCommit)frozen=true;verify(t.scope,t.reservationId);assert.deepEqual(t,stored);if(record)return structuredClone(record);assert.equal(state,'stored');state='committed';commits++;record={target:structuredClone(t),receipt:structuredClone(receipt)};if(loseAck)throw Error('lost response');return structuredClone(record);}
 };
 const binding:WorkflowTransferBinding={destinationId:claim.destinationId,mode,fingerprint:claim.fingerprint,store:{destinationId:claim.destinationId,async put(r,b){assert.equal(r.objectId,claim.objectId);assert.equal(r.expectedBytes,bytes.length);assert.equal(r.expectedSha256,sha256);puts++;assert.equal(puts,1);object=Buffer.from(b);if(losePutAck)throw Error('lost provider response');return {objectId:claim.objectId,generation:'generation-1'};},reader(ref){assert.deepEqual(ref,{objectId:claim.objectId,generation:'generation-1'});reads++;return {async *read(){if(!object)throw Error('absent');yield object;}};}}};
 const signal=new AbortController().signal;
 const newCommit=()=>createWorkflowAttachmentCommit(repo,[binding],()=>clock);
 return {
  transfer:()=>createWorkflowAttachmentTransfer(repo,[binding],()=>clock)(request,reserved,bytes,signal),
  readStored:()=>createWorkflowAttachmentReadback(repo,[binding],()=>clock)(request,reserved,signal),
  commit:(t:WorkflowStoredTarget)=>newCommit().commit(request,reserved,t,signal),
  recover:(t:WorkflowStoredTarget)=>newCommit().recover(request,reserved,t,signal),
  stats:()=>({state,puts,reads,commits,commitCalls,lookups}),
  readiness:()=>workflowAttachmentReadiness(draft(state==='committed'?{...reserveScope,visitRevision:3,submissionRevision:3}:reserveScope,[{owner,fieldId,reservationId,attachmentId:state==='committed'?attachmentId:null,bytes:bytes.length,mime:request.mime,state:state==='committed'?'committed':'unconfirmed'}])),
  losePutAck:()=>{losePutAck=true;},loseMarkerAck:()=>{loseMarkerAck=true;},
  expire:()=>{clock=reserved.expiresAt;},deny:()=>{authorized=false;},loseAck:()=>{loseAck=true;},freezeAtCommit:()=>{freezeAtCommit=true;},corrupt:()=>{object=Buffer.alloc(bytes.length,1);},barrier:(fn:()=>Promise<void>)=>{beforeCommit=fn;}
 };
}
test('complete private lifecycle composes real preflight, transfer, commit and canonical readiness for managed and BYOS',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const){const s=setup(mode);assert.equal(s.readiness().attachmentRequirementsMet,false);const target=await s.transfer();assert.equal(s.readiness().pendingCount,1);assert.equal(s.readiness().attachmentRequirementsMet,false);assert.deepEqual(await s.commit(target),receipt);assert.equal(s.readiness().attachmentRequirementsMet,true);assert.equal(s.readiness().pendingCount,0);assert.deepEqual(s.stats(),{state:'committed',puts:1,reads:2,commits:1,commitCalls:1,lookups:1});}
});
test('separate transfer coordinators cannot bypass a shared single-use claim fixture',async()=>{
 const s=setup();const outcomes=await Promise.allSettled([s.transfer(),s.transfer()]);assert.equal(outcomes.filter(x=>x.status==='fulfilled').length,1);assert.equal(outcomes.filter(x=>x.status==='rejected').length,1);assert.equal(s.stats().puts,1);assert.equal(s.stats().commits,0);
});
test('separate verified commit coordinators converge on one immutable receipt in the atomic fixture',{timeout:2000},async()=>{
 const s=setup();const target=await s.transfer();let arrived=0;let release!:()=>void;const gate=new Promise<void>(resolve=>{release=resolve;});s.barrier(async()=>{if(++arrived===2)release();await gate;});
 const results=await Promise.all([s.commit(target),s.commit(target)]);assert.deepEqual(results,[receipt,receipt]);assert.deepEqual(s.stats(),{state:'committed',puts:1,reads:3,commits:1,commitCalls:2,lookups:2});
});
test('unknown commit acknowledgement recovers historical evidence without new write or provider read',async()=>{
 const s=setup();const target=await s.transfer();s.loseAck();await assert.rejects(s.commit(target));s.expire();assert.deepEqual(await s.recover(target),receipt);assert.deepEqual(s.stats(),{state:'committed',puts:1,reads:2,commits:1,commitCalls:1,lookups:2});s.deny();await assert.rejects(s.recover(target));assert.equal(s.stats().reads,2);assert.equal(s.stats().commits,1);
});
test('a verified transfer is not sufficient when stored bytes change or the scope freezes before commit',async()=>{
 const corrupt=setup();const first=await corrupt.transfer();corrupt.corrupt();await assert.rejects(corrupt.commit(first));assert.equal(corrupt.stats().commitCalls,0);assert.equal(corrupt.readiness().pendingCount,1);assert.equal(await corrupt.recover(first),null);
 const frozen=setup();const second=await frozen.transfer();frozen.freezeAtCommit();await assert.rejects(frozen.commit(second));assert.equal(frozen.stats().commitCalls,1);assert.equal(frozen.stats().commits,0);assert.equal(frozen.readiness().pendingCount,1);assert.equal(await frozen.recover(second),null);
});
test('lost stored-marker acknowledgement permits explicit readback and a separately authorized commit',async()=>{
 for(const mode of ['talaworks_managed','byos'] as const){
  const s=setup(mode);s.loseMarkerAck();await assert.rejects(s.transfer());
  assert.deepEqual(s.stats(),{state:'stored',puts:1,reads:0,commits:0,commitCalls:0,lookups:0});
  assert.equal(s.readiness().pendingCount,1);
  await assert.rejects(s.transfer());
  const target=await s.readStored();assert.equal(target.mode,mode);
  assert.equal(s.readiness().attachmentRequirementsMet,false);
  assert.deepEqual(s.stats(),{state:'stored',puts:1,reads:1,commits:0,commitCalls:0,lookups:0});
  assert.deepEqual(await s.commit(target),receipt);
  assert.equal(s.readiness().attachmentRequirementsMet,true);
  assert.deepEqual(s.stats(),{state:'committed',puts:1,reads:2,commits:1,commitCalls:1,lookups:1});
 }
});
test('unknown provider acknowledgement without durable generation cannot become verified evidence',async()=>{
 const s=setup();s.losePutAck();await assert.rejects(s.transfer());
 await assert.rejects(s.readStored());await assert.rejects(s.transfer());
 assert.deepEqual(s.stats(),{state:'claimed',puts:1,reads:0,commits:0,commitCalls:0,lookups:0});
 assert.equal(s.readiness().pendingCount,1);assert.equal(s.readiness().attachmentRequirementsMet,false);
});
test('stored-marker recovery rechecks current authority, expiry and exact content',async()=>{
 for(const invalidate of ['deny','expire','corrupt'] as const){
  const s=setup();s.loseMarkerAck();await assert.rejects(s.transfer());s[invalidate]();
  await assert.rejects(s.readStored());
  assert.deepEqual(s.stats(),{state:'stored',puts:1,reads:invalidate==='corrupt'?1:0,commits:0,commitCalls:0,lookups:0});
  assert.equal(s.readiness().pendingCount,1);assert.equal(s.readiness().attachmentRequirementsMet,false);
 }
});
