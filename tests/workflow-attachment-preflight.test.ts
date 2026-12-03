import test from 'node:test';
import assert from 'node:assert/strict';
import {workflowAttachmentReadiness,preflightNewWorkflowAttachment,type AttachmentDraftContext} from '../src/workflow/workflow-attachment-preflight.ts';
import {MAX_STAGED_BYTES} from '../src/storage/staged-object-verifier.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const owner={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:2,stepInstanceId:u(6),templateId:u(7),submissionId:u(8)};
const scope={...owner,visitRevision:4,stepRevision:2,submissionRevision:3};
const amount=u(9),proof=u(10),extra=u(11);
const form={title:'Application',instructions:'',fields:[{id:amount,label:'Amount',description:'',required:true,type:'number'},{id:proof,label:'Proof',description:'',required:true,type:'attachment',minFiles:1,maxFiles:2,maxBytes:500,allowedMimeTypes:['application/pdf']},{id:extra,label:'Other',description:'',required:false,type:'attachment',minFiles:0,maxFiles:null,maxBytes:null,allowedMimeTypes:['image/png']}]};
const conditional={config:{visibility:[{fieldId:proof,when:{kind:'compare',fieldId:amount,op:'gte',value:100}}],routes:[],fallbackRouteIds:[]},routeIds:[]};
const row={owner,fieldId:proof,reservationId:u(12),attachmentId:u(13),bytes:100,mime:'application/pdf',state:'committed'};
const pending={...row,reservationId:u(14),attachmentId:null,state:'unconfirmed'};
const ctx=(rows:unknown[]=[],value=100):AttachmentDraftContext=>({scope,state:'draft',form,answers:{[amount]:value},snapshot:{scope,rows},conditional});
const request={fieldId:proof,requestKey:u(15),bytes:500,mime:'application/pdf',sha256:'a'.repeat(64),visitRevision:4,stepRevision:2,submissionRevision:3};
test('readiness derives conditional requirements and respects all live slot counts',()=>{
 const empty=workflowAttachmentReadiness(ctx());assert.equal(empty.attachmentRequirementsMet,false);assert.equal(empty.fields[0].canReserveNew,true);
 const ready=workflowAttachmentReadiness(ctx([row]));assert.equal(ready.attachmentRequirementsMet,true);assert.equal(ready.fields[0].committedCount,1);
 const busy=workflowAttachmentReadiness(ctx([row,pending]));assert.equal(busy.attachmentRequirementsMet,false);assert.equal(busy.pendingCount,1);assert.equal(busy.fields[0].activeCount,2);assert.equal(busy.fields[0].canReserveNew,false);assert.throws(()=>preflightNewWorkflowAttachment(ctx([row,pending]),request));
});
test('hidden files remain live until released and cannot contribute evidence or new reservations',()=>{
 const hidden=workflowAttachmentReadiness(ctx([row],99));assert.equal(hidden.fields[0].visible,false);assert.equal(hidden.fields[0].committedCount,0);assert.equal(hidden.fields[0].activeCount,1);assert.equal(hidden.fields[0].cleanupRequired,true);assert.equal(hidden.attachmentRequirementsMet,false);
 assert.throws(()=>preflightNewWorkflowAttachment(ctx([],99),request));
 for(const state of ['reserved','unconfirmed','expired','removal_pending'])assert.equal(workflowAttachmentReadiness(ctx([{...pending,state}],99)).attachmentRequirementsMet,false);
 const released=workflowAttachmentReadiness(ctx([{...row,state:'released',attachmentId:null}],99));assert.equal(released.fields[0].cleanupRequired,false);assert.equal(released.attachmentRequirementsMet,true);
});
test('request preflight returns only strict scoped metadata and respects transport versus creator policy',()=>{
 assert.deepEqual(preflightNewWorkflowAttachment(ctx(),request),{scope,fieldId:proof,requestKey:request.requestKey,bytes:500,mime:request.mime,sha256:request.sha256});
 assert.throws(()=>preflightNewWorkflowAttachment(ctx(),{...request,bytes:501}));
 const unlimited={...request,fieldId:extra,mime:'image/png',bytes:MAX_STAGED_BYTES};assert.equal(preflightNewWorkflowAttachment(ctx(),unlimited).bytes,MAX_STAGED_BYTES);
 assert.throws(()=>preflightNewWorkflowAttachment(ctx(),{...unlimited,bytes:MAX_STAGED_BYTES+1}));
 assert.equal(workflowAttachmentReadiness(ctx()).fields[1].maximum,null);
});
test('reject stale revision, wrong field/type, hidden answers, unknown request keys and invalid ownership',()=>{
 for(const bad of [{...request,visitRevision:5},{...request,stepRevision:3},{...request,submissionRevision:4},{...request,fieldId:amount},{...request,mime:'image/png'},{...request,bytes:0},{...request,sha256:'x'},{...request,filename:'private.pdf'},{...request,requestKey:'invalid'},{...request,destinationId:u(99)}])assert.throws(()=>preflightNewWorkflowAttachment(ctx(),bad));
 assert.throws(()=>workflowAttachmentReadiness(ctx([{...row,owner:{...owner,visitId:u(99)}}],99)));
 assert.throws(()=>workflowAttachmentReadiness({...ctx(),snapshot:{scope:{...scope,submissionRevision:9},rows:[]}}));
 assert.throws(()=>workflowAttachmentReadiness({...ctx(),state:'submitted'} as unknown as AttachmentDraftContext));
});
test('legacy forms remain unconditional; released rows do not consume field capacity',()=>{
 const legacy={...ctx([],99),conditional:null};assert.equal(workflowAttachmentReadiness(legacy).fields[0].visible,true);assert.equal(workflowAttachmentReadiness(legacy).attachmentRequirementsMet,false);
 const released={...pending,state:'released'};assert.equal(workflowAttachmentReadiness(ctx([row,released])).fields[0].canReserveNew,true);
 assert.equal(preflightNewWorkflowAttachment(ctx([row,released]),request).fieldId,proof);
});
test('new reservation needs room for both reserve and commit revisions',()=>{
 for(const key of ['visitRevision','submissionRevision'] as const){
  for(const revision of [2147483646,2147483647]){
   const s={...scope,[key]:revision},c={...ctx(),scope:s,snapshot:{scope:s,rows:[]}};
   assert.equal(workflowAttachmentReadiness(c).fields[0].canReserveNew,false);
   assert.throws(()=>preflightNewWorkflowAttachment(c,{...request,[key]:revision}));
  }
 }
 const s={...scope,visitRevision:2147483645,submissionRevision:2147483645,stepRevision:2147483647};
 const c={...ctx(),scope:s,snapshot:{scope:s,rows:[]}};
 assert.equal(workflowAttachmentReadiness(c).fields[0].canReserveNew,true);
 assert.deepEqual(preflightNewWorkflowAttachment(c,{...request,visitRevision:s.visitRevision,submissionRevision:s.submissionRevision,stepRevision:s.stepRevision}).scope,s);
});
