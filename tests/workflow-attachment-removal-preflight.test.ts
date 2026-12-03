import test from 'node:test';
import assert from 'node:assert/strict';
import {preflightWorkflowAttachmentRemoval as prepare} from '../src/workflow/workflow-attachment-removal-preflight.ts';
import {workflowAttachmentReadiness,type AttachmentDraftContext} from '../src/workflow/workflow-attachment-preflight.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const owner={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:2,stepInstanceId:u(6),templateId:u(7),submissionId:u(8)};
const scope={...owner,visitRevision:4,stepRevision:2,submissionRevision:3};
const amount=u(9),proof=u(10);
const form={title:'Application',instructions:'',fields:[{id:amount,label:'Amount',description:'',required:true,type:'number'},{id:proof,label:'Proof',description:'',required:true,type:'attachment',minFiles:1,maxFiles:2,maxBytes:500,allowedMimeTypes:['application/pdf']}]};
const conditional={config:{visibility:[{fieldId:proof,when:{kind:'compare',fieldId:amount,op:'gte',value:100}}],routes:[],fallbackRouteIds:[]},routeIds:[]};
const row={owner,fieldId:proof,reservationId:u(12),attachmentId:u(13),bytes:100,mime:'application/pdf',state:'committed'};
const ctx=(rows:unknown[]=[row],value=100):AttachmentDraftContext=>({scope,state:'draft',form,answers:{[amount]:value},snapshot:{scope,rows},conditional});
const request={requestKey:u(14),reservationId:row.reservationId,visitRevision:4,stepRevision:2,submissionRevision:3};
test('new removal intent is minimal, detached and permits visible or hidden attachments',()=>{
 for(const value of [99,100]){
  const c=ctx([row],value),before=structuredClone(c);const intent=prepare(c,request);
  assert.deepEqual(intent,{scope,reservationId:row.reservationId,fieldId:proof,requestKey:request.requestKey,priorState:'committed'});
  assert.ok(Object.isFrozen(intent)&&Object.isFrozen(intent.scope));assert.deepEqual(c,before);
  assert.equal(workflowAttachmentReadiness(c).fields[0].activeCount,1);
 }
});
test('reserved, unconfirmed and expired remain eligible for intent only, not release',()=>{
 for(const state of ['reserved','unconfirmed','expired'] as const){
  const c=ctx([{...row,attachmentId:null,state}],99);assert.equal(prepare(c,request).priorState,state);
  assert.equal(workflowAttachmentReadiness(c).pendingCount,1);
 }
});
test('reject released, already pending removal and missing reservation on new intent path',()=>{
 for(const state of ['released','removal_pending'])assert.throws(()=>prepare(ctx([{...row,state,attachmentId:null}]),request));
 assert.throws(()=>prepare(ctx([]),request));
});
test('reject stale and extra request data, foreign or malformed rows and non-editable states',()=>{
 for(const bad of [{...request,visitRevision:5},{...request,stepRevision:3},{...request,submissionRevision:4},{...request,requestKey:'bad'},{...request,reservationId:u(99)},{...request,filename:'private'},{...request,generation:'gen-1'},{...request,fieldId:proof}])assert.throws(()=>prepare(ctx(),bad));
 assert.throws(()=>prepare(ctx([row,{...row,reservationId:u(99),owner:{...owner,applicantId:u(99)}}]),request));
 assert.throws(()=>prepare(ctx([row,row]),request));
 assert.throws(()=>prepare({...ctx(),state:'submitted'} as unknown as AttachmentDraftContext,request));
 assert.throws(()=>prepare({...ctx(),snapshot:{scope:{...scope,visitRevision:5},rows:[row]}},request));
});
test('intent requires headroom for both proposed mutation increments, not step increment',()=>{
 for(const key of ['visitRevision','submissionRevision'] as const){
  for(const revision of [2147483646,2147483647]){
   const s={...scope,[key]:revision};assert.throws(()=>prepare({...ctx(),scope:s,snapshot:{scope:s,rows:[row]}},{...request,[key]:revision}));
  }
 }
 const s={...scope,visitRevision:2147483645,submissionRevision:2147483645,stepRevision:2147483647};
 assert.deepEqual(prepare({...ctx(),scope:s,snapshot:{scope:s,rows:[row]}},{...request,visitRevision:s.visitRevision,submissionRevision:s.submissionRevision,stepRevision:s.stepRevision}).scope,s);
});
