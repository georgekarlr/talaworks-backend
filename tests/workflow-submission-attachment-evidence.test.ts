import test from 'node:test';
import assert from 'node:assert/strict';
import {prepareWorkflowSubmissionAttachmentEvidence as prepare} from '../src/workflow/workflow-submission-attachment-evidence.ts';
import {parseHistoricalWorkflowAttachmentEvidence as history} from '../src/workflow/workflow-submission-attachment-history.ts';
import type {AttachmentDraftContext} from '../src/workflow/workflow-attachment-preflight.ts';
const u=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const owner={organizationId:u(1),groupId:u(2),applicationId:u(3),applicantId:u(4),visitId:u(5),workflowVersion:2,stepInstanceId:u(6),templateId:u(7),submissionId:u(8)};
const scope={...owner,visitRevision:4,stepRevision:2,submissionRevision:3};
const amount=u(9),proof=u(10),extra=u(11);
const form={title:'Application',instructions:'',fields:[{id:amount,label:'Amount',description:'',required:true,type:'number'},{id:proof,label:'Proof',description:'',required:true,type:'attachment',minFiles:1,maxFiles:2,maxBytes:500,allowedMimeTypes:['application/pdf']},{id:extra,label:'Other',description:'',required:false,type:'attachment',minFiles:0,maxFiles:null,maxBytes:null,allowedMimeTypes:['image/png']}]};
const conditional={config:{visibility:[{fieldId:proof,when:{kind:'compare',fieldId:amount,op:'gte',value:100}}],routes:[],fallbackRouteIds:[]},routeIds:[]};
const row={owner,fieldId:proof,reservationId:u(12),attachmentId:u(14),bytes:100,mime:'application/pdf',state:'committed'};
const other={...row,fieldId:extra,reservationId:u(13),attachmentId:u(15),mime:'image/png'};
const ctx=(rows:unknown[],value=100):AttachmentDraftContext=>({scope,state:'draft',form,answers:{[amount]:value},snapshot:{scope,rows},conditional});
test('submission evidence is deterministic, minimal and pinned to pre-submit scope',()=>{
 const first=prepare(ctx([other,row])),second=prepare(ctx([row,other]));
 assert.deepEqual(first,second);
 assert.deepEqual(first,{scope,attachments:[{attachmentId:row.attachmentId,fieldId:proof,bytes:100,mime:'application/pdf'},{attachmentId:other.attachmentId,fieldId:extra,bytes:100,mime:'image/png'}]});
 assert.deepEqual(prepare({...ctx([row]),conditional:null}).attachments,first.attachments.slice(0,1));
});
test('candidate evidence is detached and frozen at every nested level',()=>{
 const s={...scope},r={...row,owner:{...owner}},rows=[r];
 const evidence=prepare({...ctx(rows),scope:s,snapshot:{scope:s,rows}});
 s.visitRevision++;r.bytes=1;rows.length=0;
 assert.equal(evidence.scope.visitRevision,4);assert.equal(evidence.attachments[0].bytes,100);
 for(const value of [evidence,evidence.scope,evidence.attachments,evidence.attachments[0]])assert.equal(Object.isFrozen(value),true);
});
test('unresolved rows, hidden committed files and missing required evidence block submission',()=>{
 for(const state of ['reserved','unconfirmed','expired','removal_pending'])assert.throws(()=>prepare(ctx([row,{...other,state,attachmentId:null}])));
 assert.throws(()=>prepare(ctx([row],99)));assert.throws(()=>prepare(ctx([])));
 assert.deepEqual(prepare(ctx([{...row,state:'released',attachmentId:null}],99)).attachments,[]);
 assert.throws(()=>prepare({...ctx([row]),answers:{}}));
});
test('stale scope, wrong ownership, leaked storage metadata and non-draft states fail closed',()=>{
 assert.throws(()=>prepare({...ctx([row]),snapshot:{scope:{...scope,visitRevision:5},rows:[row]}}));
 assert.throws(()=>prepare(ctx([{...row,owner:{...owner,applicantId:u(99)}}])));
 assert.throws(()=>prepare(ctx([{...row,objectId:u(99)}])));
 assert.throws(()=>prepare(ctx([row,{...row,reservationId:u(99)}])));
 assert.throws(()=>prepare({...ctx([row]),state:'submitted'} as unknown as AttachmentDraftContext));
});
test('historical evidence round trips from serialized accepted data without live reservation rows',()=>{
 const accepted=ctx([other,row]),e=prepare(accepted),raw=JSON.parse(JSON.stringify(e));
 const result=history(scope,raw,{form:accepted.form,answers:accepted.answers,conditional:accepted.conditional});
 assert.deepEqual(result,e);raw.scope.visitRevision++;raw.attachments[0].bytes=1;raw.attachments.length=0;
 assert.deepEqual(result,e);
 for(const value of [result,result.scope,result.attachments,result.attachments[0]])assert.equal(Object.isFrozen(value),true);
 assert.deepEqual(history(scope,JSON.parse(JSON.stringify(prepare({...accepted,conditional:null}))),{...accepted,conditional:null}),e);
});
test('historical scope requires exact accepted owner and revisions, not latest draft',()=>{
 const accepted=ctx([row]),e=prepare(accepted);
 for(const [key,value] of [['applicantId',u(99)],['submissionId',u(99)],['workflowVersion',3],['visitRevision',5],['stepRevision',3],['submissionRevision',4]] as const){
  assert.throws(()=>history({...scope,[key]:value},e,accepted));
  assert.throws(()=>history(scope,{...e,scope:{...scope,[key]:value}},accepted));
 }
});
test('historical evidence rejects malformed envelope, ordering, duplicates and leaked metadata',()=>{
 const accepted=ctx([row,other]),e=prepare(accepted),[a,b]=e.attachments;
 for(const raw of [null,{...e,filename:'private'},{...e,attachments:null},{...e,attachments:[b,a]},{...e,attachments:[a,a]},{...e,attachments:[{...a,objectId:u(99)},b]},{...e,attachments:[{...a,bytes:0},b]},{...e,attachments:[{...a,mime:'image/png'},b]},{...e,attachments:[{...a,fieldId:amount},b]}])assert.throws(()=>history(scope,raw,accepted));
});
test('historical evidence reuses accepted form requirements and conditional visibility',()=>{
 const accepted=ctx([row]),e=prepare(accepted);
 assert.throws(()=>history(scope,{...e,attachments:[]},accepted));
 assert.throws(()=>history(scope,{...e,attachments:[{...e.attachments[0],bytes:501}]},accepted));
 assert.throws(()=>history(scope,e,{...accepted,answers:{[amount]:99}}));
 assert.throws(()=>history(scope,e,{...accepted,answers:{}}));
 const hidden=ctx([],99),empty=prepare(hidden);
 assert.deepEqual(history(scope,empty,hidden),empty);
 const hiddenAnswer={...accepted,form:{...form,fields:[...form.fields,{id:u(16),label:'Hidden',description:'',required:false,type:'short_text'}]},conditional:{config:{...conditional.config,visibility:[...conditional.config.visibility,{fieldId:u(16),when:{kind:'compare',fieldId:amount,op:'lt',value:100}}]},routeIds:[]},answers:{[amount]:100,[u(16)]:'unexpected'}};
 assert.throws(()=>history(scope,e,hiddenAnswer));
});
